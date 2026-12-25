// A host's protocol is changed in its editor: what no longer has a row there
// does not stop it from being saved, nor is it lost.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/hosts/editors.dart';
import 'package:openward/l10n/l10n.dart';
import 'package:openward/src/rust/api/vault.dart';
import 'package:openward/ui/themes.dart';

import 'fakes.dart';
import 'lock_fakes.dart';

const _env = [EnvVar(name: 'LANG', value: 'C')];

class _Core extends LockCore {
  HostSpec? kept;

  @override
  HostDetail host({required String id}) => HostDetail(
    id: id,
    rev: BigInt.one,
    spec: const HostSpec(
      label: 'web',
      address: 'web.example.com',
      settings: SettingsSpec(protocol: ProtocolKind.ssh, env: _env),
    ),
    effective: const SettingsSpec(),
    origins: const [],
  );

  @override
  Future<BigInt> updateHost({
    required String id,
    required BigInt rev,
    required HostSpec spec,
    HostSpec? base,
  }) async {
    kept = spec;
    return BigInt.two;
  }
}

void main() {
  final es = lookupAppLocalizations(const Locale('es'));

  /// The editor of an SSH host, with a variable written wrong.
  Future<_Core> open(WidgetTester tester) async {
    // Tall enough for all of it.
    tester.view.physicalSize = const Size(1280, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final core = _Core();
    late BuildContext root;
    late WidgetRef ref;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: fakeContainer(core),
        child: MaterialApp(
          theme: materialTheme(OwThemes.grafito),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('es'),
          home: Scaffold(
            body: Consumer(
              builder: (context, r, _) {
                root = context;
                ref = r;
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    unawaited(showHostEditor(root, ref, id: 'web'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('settings.env')), 'LANG');
    await tester.pumpAndSettle();
    return core;
  }

  testWidgets('what the protocol does not use does not stop it', (
    tester,
  ) async {
    final core = await open(tester);
    await tester.tap(find.byKey(const ValueKey('settings.protocol')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Telnet').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings.env')), findsNothing);
    await tester.tap(find.text(es.save));
    await tester.pumpAndSettle();
    expect(find.text(es.envVarsInvalid), findsNothing);
    expect(core.kept?.settings.protocol, ProtocolKind.telnet);
    // As it was: neither what cannot be read nor what its group has.
    expect(core.kept?.settings.env, _env);
  });

  testWidgets('what it uses does, where it is', (tester) async {
    final core = await open(tester);
    await tester.tap(find.text(es.save));
    await tester.pumpAndSettle();
    expect(core.kept, isNull);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('settings.env')),
        matching: find.text(es.envVarsInvalid),
      ),
      findsOneWidget,
    );
  });
}
