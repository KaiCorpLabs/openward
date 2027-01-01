// A tag that was typed and not added with Enter is not lost.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/hosts/editor/rows.dart' show addTags;
import 'package:vaelik/l10n/app_localizations_es.dart';

import 'host_address_test.dart' show EditedHost, openEditor, saveEditor;
import 'phone.dart';

void main() {
  setUpAll(initPhone);

  final l = AppLocalizationsEs();
  final field = find.byKey(const ValueKey('host.tags'));

  test('tags come separated by commas, each once', () {
    final tags = ['web'];
    addTags(tags, ' prod, web,, eu ,prod');
    expect(tags, ['web', 'prod', 'eu']);
    addTags(tags, ' ');
    expect(tags, hasLength(3));
  });

  testWidgets('saving adds the tag being typed', (tester) async {
    final core = EditedHost();
    await openEditor(tester, core);
    await tester.enterText(field, 'eu,');
    await tester.pumpAndSettle();
    expect(find.byTooltip(l.removeTag('eu')), findsOneWidget);
    await tester.enterText(field, 'prod');
    await saveEditor(tester);
    expect(core.kept?.tags, ['eu', 'prod']);
    await endPhone(tester);
  });

  testWidgets('with a mouse, what removes one is big enough to press', (
    tester,
  ) async {
    await openEditor(tester, EditedHost());
    await tester.enterText(field, 'eu,');
    await tester.pumpAndSettle();
    // The button itself: a test's platform makes room for a finger around it.
    final button = find.descendant(
      of: find.ancestor(
        of: find.byTooltip(l.removeTag('eu')),
        matching: find.byType(IconButton),
      ),
      matching: find.byType(InkWell),
    );
    expect(tester.getSize(button), const Size.square(28));
    await endPhone(tester);
  });

  testWidgets('leaving with one asks first', (tester) async {
    await openEditor(tester, EditedHost());
    await tester.enterText(field, 'prod');
    await tester.tap(find.widgetWithText(OutlinedButton, l.cancel));
    await tester.pumpAndSettle();
    expect(find.text(l.discardChangesTitle), findsOneWidget);
    await endPhone(tester);
  });
}
