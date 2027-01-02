// What is typed as a host's address, taken apart before it is saved.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/hosts/editors.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/src/rust/api/vault.dart';

import 'lock_fakes.dart';
import 'phone.dart';

/// A core with the host «web», which keeps what its editor saves.
class EditedHost extends LockCore {
  EditedHost({
    this.address = 'web.example.com',
    this.settings = const SettingsSpec(),
    this.fromGroup = const SettingsSpec(),
  });

  final String address;
  final SettingsSpec settings;

  /// What its group gives it.
  final SettingsSpec fromGroup;

  /// What was saved last.
  HostSpec? kept;

  @override
  HostDetail host({required String id}) => HostDetail(
    id: id,
    rev: BigInt.one,
    spec: HostSpec(
      label: 'web',
      address: address,
      groupId: 'prod',
      settings: settings,
    ),
    effective: const SettingsSpec(),
    origins: const [],
  );

  @override
  InheritedView inherited({
    String? groupId,
    IdentityChoice? identity,
    required String identityId,
  }) => InheritedView(effective: fromGroup, origins: const []);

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

/// The editor of «web», or of the host [id] (null: a new one), in a window
/// tall enough for all of it.
Future<void> openEditor(
  WidgetTester tester,
  EditedHost core, {
  String? id = 'web',
  Size size = const Size(1280, 4000),
}) async {
  Device.debugMobile = false;
  late BuildContext root;
  late WidgetRef ref;
  await startPhone(
    tester,
    phoneContainer(core),
    size: size,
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
  unawaited(showHostEditor(root, ref, id: id));
  await tester.pumpAndSettle();
}

Future<void> saveEditor(WidgetTester tester) async {
  await tester.tap(
    find.widgetWithText(FilledButton, AppLocalizationsEs().save),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(initPhone);

  final l = AppLocalizationsEs();
  final address = find.byKey(const ValueKey('host.address'));

  String typed(WidgetTester tester, String key) =>
      tester.widget<TextField>(find.byKey(ValueKey(key))).controller!.text;

  testWidgets('a user and a port in the address go to their fields', (
    tester,
  ) async {
    final core = EditedHost(
      settings: const SettingsSpec(user: 'root', port: 22),
    );
    await openEditor(tester, core);
    await tester.enterText(address, ' admin@10.0.0.5:2222 ');
    await saveEditor(tester);
    expect(core.kept?.address, '10.0.0.5');
    expect(core.kept?.settings.user, 'admin');
    expect(core.kept?.settings.port, 2222);
    await endPhone(tester);
  });

  testWidgets('they go as soon as the address is left', (tester) async {
    final core = EditedHost();
    await openEditor(tester, core);
    expect(find.byKey(const ValueKey('settings.port')), findsNothing);
    await tester.enterText(address, 'ssh://admin@10.0.0.5:2222');
    await tester.enterText(find.byKey(const ValueKey('host.label')), 'web');
    await tester.pumpAndSettle();
    expect(typed(tester, 'host.address'), '10.0.0.5');
    expect(typed(tester, 'settings.user'), 'admin');
    expect(typed(tester, 'settings.port'), '2222');
    expect(core.kept, isNull);
    await endPhone(tester);
  });

  testWidgets('not when it is the window that is left', (tester) async {
    await openEditor(tester, EditedHost());
    await tester.enterText(address, '10.0.0.5:22');
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    tester.widget<TextField>(address).focusNode!.unfocus();
    await tester.pump();
    expect(typed(tester, 'host.address'), '10.0.0.5:22');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await endPhone(tester);
  });

  testWidgets('nor when a question goes over it', (tester) async {
    final core = EditedHost();
    await openEditor(tester, core);
    await tester.enterText(address, 'web:2');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text(l.discardChangesTitle), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(l.cancel),
      ),
    );
    await tester.pumpAndSettle();
    expect(typed(tester, 'host.address'), 'web:2');
    expect(find.byKey(const ValueKey('settings.port')), findsNothing);
    await tester.enterText(address, 'web:2222');
    await saveEditor(tester);
    expect(core.kept?.address, 'web');
    expect(core.kept?.settings.port, 2222);
    await endPhone(tester);
  });

  testWidgets('an IPv6 address is saved without its brackets', (tester) async {
    final core = EditedHost();
    await openEditor(tester, core);
    await tester.enterText(address, '[2001:db8::1]');
    await saveEditor(tester);
    expect(core.kept?.address, '2001:db8::1');
    expect(core.kept?.settings.port, isNull);
    await endPhone(tester);
  });

  for (final (text, why) in [
    ('a b', l.addressInvalid),
    ('telnet://sw-1', l.addressInvalid),
    ('serial://COM3', l.addressInvalid),
    ('ops:secret@web', l.addressWithPassword),
    ('web:70000', l.portRange),
    ('', l.missingAddress),
  ]) {
    testWidgets('«$text» is not the address of an SSH host', (tester) async {
      final core = EditedHost();
      await openEditor(tester, core);
      await tester.enterText(address, text);
      await saveEditor(tester);
      expect(core.kept, isNull);
      final error = find.descendant(of: address, matching: find.text(why));
      expect(error, findsOneWidget);
      expect(tester.widget<TextField>(address).focusNode!.hasFocus, isTrue);
      await tester.enterText(address, 'web');
      await tester.pumpAndSettle();
      expect(error, findsNothing);
      await endPhone(tester);
    });
  }

  group('with a ProxyCommand it is any name', () {
    const command = SettingsSpec(
      route: RouteKind.command,
      proxyCommand: 'tool %h',
    );

    for (final (where, here, fromGroup) in [
      ('its own', command, const SettingsSpec()),
      ("its group's", const SettingsSpec(), command),
    ]) {
      for (final name in ['project:region:instance', 'vm:2', 'ops@target']) {
        testWidgets('«$name» is saved as it was, with $where', (tester) async {
          final core = EditedHost(
            address: name,
            settings: here,
            fromGroup: fromGroup,
          );
          await openEditor(tester, core);
          await saveEditor(tester);
          expect(core.kept?.address, name);
          expect(core.kept?.settings.user, isNull);
          expect(core.kept?.settings.port, isNull);
          expect(core.kept?.settings.route, here.route);
          await endPhone(tester);
        });
      }

      testWidgets('another can be typed, with $where', (tester) async {
        final core = EditedHost(settings: here, fromGroup: fromGroup);
        await openEditor(tester, core);
        await tester.enterText(address, 'team/vm:2');
        await tester.enterText(find.byKey(const ValueKey('host.label')), 'vm');
        await tester.pumpAndSettle();
        expect(typed(tester, 'host.address'), 'team/vm:2');
        await saveEditor(tester);
        expect(core.kept?.address, 'team/vm:2');
        expect(core.kept?.settings.port, isNull);
        await endPhone(tester);
      });
    }

    testWidgets('but not none', (tester) async {
      final core = EditedHost(settings: command);
      await openEditor(tester, core);
      await tester.enterText(address, ' ');
      await saveEditor(tester);
      expect(core.kept, isNull);
      expect(
        find.descendant(of: address, matching: find.text(l.missingAddress)),
        findsOneWidget,
      );
      await endPhone(tester);
    });

    testWidgets("nor when the host does not use its group's", (tester) async {
      final core = EditedHost(
        settings: const SettingsSpec(route: RouteKind.direct),
        fromGroup: command,
      );
      await openEditor(tester, core);
      await tester.enterText(address, 'web:2222');
      await saveEditor(tester);
      expect(core.kept?.address, 'web');
      expect(core.kept?.settings.port, 2222);
      await endPhone(tester);
    });
  });

  testWidgets("a Telnet host's can say so", (tester) async {
    final core = EditedHost(
      settings: const SettingsSpec(protocol: ProtocolKind.telnet),
    );
    await openEditor(tester, core);
    await tester.enterText(address, 'telnet://sw-1:2323');
    await saveEditor(tester);
    expect(core.kept?.address, 'sw-1');
    expect(core.kept?.settings.port, 2323);
    expect(core.kept?.settings.protocol, ProtocolKind.telnet);
    await endPhone(tester);
  });

  testWidgets('a serial port is saved as it is written', (tester) async {
    final core = EditedHost(
      address: '/dev/ttyUSB0',
      settings: const SettingsSpec(protocol: ProtocolKind.serial),
    );
    await openEditor(tester, core);
    await tester.enterText(
      find.byKey(const ValueKey('serial.port')),
      '/dev/serial/by-id/usb-a:1',
    );
    await saveEditor(tester);
    expect(core.kept?.address, '/dev/serial/by-id/usb-a:1');
    await endPhone(tester);
  });
}
