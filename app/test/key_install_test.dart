// Where a public key is put, by what is typed.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/keys/key_dialogs.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/src/rust/api/keychain.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/api/sftp.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/ui/themes.dart';

import 'address_fake.dart';
import 'fakes.dart';

class _Server extends Fake implements SftpBrowser {
  @override
  void close() {}
  @override
  void dispose() {}
}

class _Core extends FakeVaelik {
  @override
  SftpBrowser sftp() => _Server();

  @override
  Stream<SessionEvent> connectSftp({
    required SftpBrowser browser,
    required String hostId,
  }) {
    calls.add('host $hostId');
    return const Stream.empty();
  }

  @override
  Stream<SessionEvent> connectSftpAddress({
    required SftpBrowser browser,
    required String address,
    String? user,
    int? port,
  }) {
    calls.add('address $user $address $port');
    return const Stream.empty();
  }
}

void main() {
  setUpAll(initAddresses);
  Finder key(String name) => find.byKey(ValueKey('installKey.$name'));
  final l = lookupAppLocalizations(const Locale('es'));

  HostView host(String id, String label, String address) => HostView(
    id: id,
    label: label,
    address: address,
    tags: const [],
    user: 'deploy',
    port: 22,
    protocol: ProtocolKind.ssh,
    terminalScheme: '',
    startupSnippet: '',
  );

  Future<_Core> open(WidgetTester tester, {List<HostView>? hosts}) async {
    final core = _Core()
      ..hostList = hosts ?? [host('h1', 'bd-prod', '10.0.0.50')];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [vaelikProvider.overrideWithValue(core)],
        child: MaterialApp(
          theme: materialTheme(OwThemes.grafito),
          locale: const Locale('es'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(),
        ),
      ),
    );
    unawaited(
      showInstallKeyDialog(
        tester.element(find.byType(Scaffold)),
        const SshKey(
          path: '~/.ssh/a',
          name: 'a',
          algorithm: 'Ed25519',
          fingerprint: 'SHA256:synthetic',
          encrypted: false,
          securityKey: false,
          hasPublic: true,
          certificate: false,
          usedBy: [],
          damaged: false,
        ),
        'ssh-ed25519 A',
      ),
    );
    await tester.pumpAndSettle();
    return core;
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(key('query'), text);
    await tester.pump();
  }

  Future<void> enter(WidgetTester tester) async {
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
  }

  testWidgets('a whole address gets the key, not the host it is the start of', (
    tester,
  ) async {
    final core = await open(tester);
    await type(tester, '10.0.0.5');
    expect(
      tester.getTopLeft(key('typed')).dy,
      lessThan(tester.getTopLeft(key('host.bd-prod')).dy),
    );
    await enter(tester);
    expect(core.calls, ['address null 10.0.0.5 null']);
  });

  testWidgets('the address of a saved host is the host', (tester) async {
    final core = await open(tester);
    await type(tester, '10.0.0.50');
    expect(key('typed'), findsNothing);
    await enter(tester);
    expect(core.calls, ['host h1']);
  });

  testWidgets('the arrows go from the address to the hosts', (tester) async {
    final core = await open(tester);
    await type(tester, '10.0.0.5');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await enter(tester);
    expect(core.calls, ['host h1']);
  });

  testWidgets('the arrows keep the chosen host in view', (tester) async {
    String name(int i) => 'web-${'$i'.padLeft(2, '0')}';
    final core = await open(
      tester,
      hosts: [for (var i = 1; i <= 20; i++) host('h$i', name(i), '10.0.0.$i')],
    );
    Future<void> press(LogicalKeyboardKey arrow, int times) async {
      for (var i = 0; i < times; i++) {
        await tester.sendKeyEvent(arrow);
        await tester.pump();
      }
      await tester.pump();
    }

    void inView(int i) {
      final row = key('host.${name(i)}');
      expect(row, findsOneWidget);
      final list = tester.getRect(
        find.ancestor(of: row, matching: find.byType(Scrollable)).first,
      );
      final at = tester.getRect(row);
      expect(at.top, greaterThanOrEqualTo(list.top - 0.01));
      expect(at.bottom, lessThanOrEqualTo(list.bottom + 0.01));
    }

    await press(LogicalKeyboardKey.arrowDown, 12);
    inView(13);
    // Back to the first, and round to the last.
    await press(LogicalKeyboardKey.arrowUp, 12);
    inView(1);
    await press(LogicalKeyboardKey.arrowUp, 1);
    inView(20);
    await enter(tester);
    expect(core.calls, ['host h20']);
  });

  testWidgets('what cannot get a key says why', (tester) async {
    final core = await open(tester);
    await type(tester, 'ops:secret@nas');
    expect(find.text(l.addressWithPassword), findsOneWidget);
    await type(tester, 'nas:99999');
    expect(find.text(l.portRange), findsOneWidget);
    // Not over Telnet.
    await type(tester, 'telnet://nas');
    expect(key('typed'), findsNothing);
    expect(find.text(l.installKeyNoHosts), findsOneWidget);
    await enter(tester);
    expect(core.calls, isEmpty);
  });
}
