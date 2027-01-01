// The identity editor over a core that is not there.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/hosts/editors.dart' show agentSocketExample;
import 'package:vaelik/identities/identity_editor.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/src/rust/api/identities.dart';

import 'lock_fakes.dart';
import 'phone.dart';

class _Core extends LockCore {
  IdentitySpec? kept;

  @override
  Future<String> createIdentity({required IdentitySpec spec}) async {
    kept = spec;
    return 'deploy';
  }

  @override
  Future<KeyView> keyInfo({
    required String path,
    required List<String> certificateFiles,
  }) async => KeyView(path: path, state: KeyStateKind.found);
}

void main() {
  setUpAll(initPhone);

  final l = AppLocalizationsEs();
  final path = find.byKey(const ValueKey('identity.keyPath'));

  Future<_Core> open(WidgetTester tester) async {
    Device.debugMobile = false;
    final core = _Core();
    late BuildContext root;
    late WidgetRef ref;
    await startPhone(
      tester,
      phoneContainer(core),
      size: const Size(1280, 1600),
      home: Scaffold(
        body: Consumer(
          builder: (context, r, _) {
            root = context;
            ref = r;
            return const SizedBox();
          },
        ),
      ),
    );
    unawaited(showIdentityEditor(root, ref));
    await tester.pumpAndSettle();
    return core;
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, l.save));
    await tester.pumpAndSettle();
  }

  testWidgets('saving adds the key path being typed', (tester) async {
    final core = await open(tester);
    await tester.enterText(
      find.byKey(const ValueKey('identity.label')),
      'deploy',
    );
    await tester.enterText(path, '/srv/keys/a');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.enterText(path, '/srv/keys/b');
    await save(tester);
    expect(core.kept?.identityFiles, ['/srv/keys/a', '/srv/keys/b']);
    await endPhone(tester);
  });

  testWidgets('what stops it from saving leaves the key in the list', (
    tester,
  ) async {
    final core = await open(tester);
    await tester.enterText(path, '/srv/keys/a');
    await save(tester);
    expect(core.kept, isNull);
    expect(find.text(l.identityNeedsName), findsOneWidget);
    expect(find.byTooltip(l.removeKey), findsOneWidget);
    expect(tester.widget<TextField>(path).controller!.text, isEmpty);
    await endPhone(tester);
  });

  testWidgets('the example of an agent socket is one of this system', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text(l.agentOtherSocket));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == agentSocketExample,
      ),
      findsOneWidget,
    );
    await endPhone(tester);
  });
}
