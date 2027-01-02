// A host's protocol is changed in its editor: what no longer has a row there
// does not stop it from being saved, nor is it lost.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/hosts/editor/settings_fields.dart';
import 'package:vaelik/hosts/editors.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/src/rust/api/snippets.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/ui/themes.dart';

import 'address_fake.dart';
import 'fakes.dart';
import 'host_address_test.dart' show EditedHost, openEditor, saveEditor;
import 'lock_fakes.dart';
import 'phone.dart' show endPhone;

const _env = [EnvVar(name: 'LANG', value: 'C')];

class _Core extends LockCore {
  _Core({this.snippet});

  /// The host's snippet on connect.
  final String? snippet;
  HostSpec? kept;

  @override
  HostDetail host({required String id}) => HostDetail(
    id: id,
    rev: BigInt.one,
    spec: HostSpec(
      label: 'web',
      address: 'web.example.com',
      settings: SettingsSpec(
        protocol: ProtocolKind.ssh,
        env: _env,
        startupSnippet: snippet,
      ),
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
    tellChange();
    return BigInt.two;
  }
}

void main() {
  setUpAll(initAddresses);

  final es = lookupAppLocalizations(const Locale('es'));

  /// The editor of an SSH host, with a variable written wrong.
  Future<_Core> open(WidgetTester tester, {String? snippet}) async {
    // Tall enough for all of it.
    tester.view.physicalSize = const Size(1280, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final core = _Core(snippet: snippet)
      ..snippetList = [
        SnippetView(
          id: 's1',
          rev: BigInt.one,
          spec: const SnippetSpec(
            label: 'Versión',
            script: 'show version',
            typeOnly: false,
          ),
          variables: const SnippetVariables(asked: [], builtins: []),
          requiresReview: false,
        ),
      ];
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

  /// CX-111: it would be typed at the login. It says so, and keeps it for
  /// when the host is not over Telnet any more.
  testWidgets('over Telnet, its snippet on connect is not used', (
    tester,
  ) async {
    final core = await open(tester, snippet: 's1');
    final field = find.byKey(const ValueKey('settings.startupSnippet'));
    final note = find.byKey(const ValueKey('settings.startupSnippetTelnet'));
    expect(field, findsOneWidget);
    expect(note, findsNothing);
    await tester.tap(find.byKey(const ValueKey('settings.protocol')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Telnet').last);
    await tester.pumpAndSettle();
    // Still there, to take it away.
    expect(field, findsOneWidget);
    expect(tester.widget<Text>(note).data, es.startupSnippetTelnet);
    await tester.tap(find.text(es.save));
    await tester.pumpAndSettle();
    expect(core.kept?.settings.startupSnippet, 's1');
  });

  testWidgets('over Telnet without one there is nothing to say', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('settings.protocol')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Telnet').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings.startupSnippet')), findsNothing);
    expect(
      find.byKey(const ValueKey('settings.startupSnippetTelnet')),
      findsNothing,
    );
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

  group('what stops it is in view, with the focus', () {
    final route = find.byKey(const ValueKey('settings.route'));
    final jump = find.byKey(const ValueKey('jump.address'));
    Finder on(Finder field, String text) =>
        find.descendant(of: field, matching: find.text(text));
    bool focused(WidgetTester tester, String field) => tester
        .widget<SettingsFields>(find.byType(SettingsFields))
        .form
        .focus[field]!
        .hasFocus;

    testWidgets('a route with no jumps, in a small window', (tester) async {
      final core = EditedHost(
        settings: const SettingsSpec(route: RouteKind.jump),
      );
      await openEditor(tester, core, size: const Size(900, 420));
      expect(route.hitTestable(), findsNothing);
      await saveEditor(tester);
      expect(core.kept, isNull);
      expect(on(route, es.missingJump), findsOneWidget);
      expect(route.hitTestable(), findsOneWidget);
      expect(focused(tester, 'route'), isTrue);
      await endPhone(tester);
    });

    testWidgets('a jump that is not an address', (tester) async {
      final core = EditedHost(
        settings: const SettingsSpec(route: RouteKind.jump),
      );
      await openEditor(tester, core);
      await tester.enterText(jump, 'bastion:port');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(on(jump, es.jumpInvalid), findsOneWidget);
      expect(focused(tester, 'jump'), isTrue);
      await tester.enterText(jump, 'bastion');
      await tester.pumpAndSettle();
      expect(on(jump, es.jumpInvalid), findsNothing);
      // Saved with no Enter: it was meant to go.
      await saveEditor(tester);
      expect(core.kept?.settings.jumps, const [JumpSpec(address: 'bastion')]);
      await endPhone(tester);
    });

    testWidgets('a proxy, until its port is typed', (tester) async {
      final core = EditedHost(
        settings: const SettingsSpec(
          proxy: ProxyKind.socks5,
          proxyHost: 'proxy.example.com',
        ),
      );
      await openEditor(tester, core);
      final server = find.byKey(const ValueKey('settings.proxyHost'));
      await saveEditor(tester);
      expect(on(server, es.missingProxy), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('settings.proxyPort')),
        '1080',
      );
      await tester.pumpAndSettle();
      expect(on(server, es.missingProxy), findsNothing);
      await saveEditor(tester);
      expect(core.kept?.settings.proxyPort, 1080);
      await endPhone(tester);
    });
  });
}
