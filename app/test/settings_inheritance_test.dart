// What an item inherits, asked of the object that the sections of its editor
// share, without the editor; and a section on its own.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/hosts/editor/authentication_section.dart';
import 'package:vaelik/hosts/editor/form.dart';
import 'package:vaelik/hosts/editor/inheritance.dart';
import 'package:vaelik/identities/identities.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/src/rust/api/identities.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/ui/themes.dart';

import 'fakes.dart';
import 'lock_fakes.dart';

/// The group «prod» gives [prod], and the identity «ops», its user.
class _Core extends LockCore {
  _Core(this.prod, this.origins);

  SettingsSpec prod;
  final List<FieldOrigin> origins;

  @override
  Future<List<IdentityView>> identities() async => [
    IdentityView(
      id: 'ops',
      rev: BigInt.one,
      spec: const IdentitySpec(label: 'Operations', user: 'ops'),
      keys: const [],
      groups: const [],
      hosts: const [],
      chooserIds: const [],
      hostCount: 0,
    ),
  ];

  @override
  InheritedView inherited({
    String? groupId,
    IdentityChoice? identity,
    required String identityId,
  }) => identity == IdentityChoice.use
      ? InheritedView(
          effective: const SettingsSpec(user: 'ops'),
          origins: [
            FieldOrigin(
              field: 'user',
              origin: OriginKind.identity,
              identityId: identityId,
            ),
          ],
        )
      : groupId == 'prod'
      ? InheritedView(effective: prod, origins: origins)
      : const InheritedView(effective: SettingsSpec(), origins: []);
}

void main() {
  final es = lookupAppLocalizations(const Locale('es'));

  late _Core core;
  late ProviderContainer container;

  /// What an item in «prod» inherits, with settings of its [own].
  SettingsInheritance inherits({
    SettingsSpec own = const SettingsSpec(),
    SettingsSpec prod = const SettingsSpec(),
    List<FieldOrigin> origins = const [],
    bool isHost = true,
  }) {
    final form = SettingsForm(own);
    addTearDown(form.dispose);
    core = _Core(prod, origins);
    container = fakeContainer(core);
    return SettingsInheritance(form, container.read, isHost: isHost)
      ..resolve('prod');
  }

  test('a value of the group, and the name of the group', () {
    final it = inherits(
      prod: const SettingsSpec(
        user: 'deploy',
        route: RouteKind.jump,
        jumps: [
          JumpSpec(hostId: 'web'),
          JumpSpec(hostId: 'gone'),
        ],
      ),
      origins: const [
        FieldOrigin(field: 'user', origin: OriginKind.group, groupId: 'prod'),
        FieldOrigin(field: 'port', origin: OriginKind.default_),
      ],
    );
    expect(it.value(es, 'user'), 'deploy');
    expect(it.origin(es, 'user'), es.fromGroup('Producción'));
    expect(it.origin(es, 'port'), es.fromDefault);
    expect(it.origin(es, 'term'), es.fromNowhere);
    expect(it.origin(es, 'identity'), es.noIdentityInherited);
    expect(it.value(es, 'route'), es.jumpVia('web-1 → ${es.deletedHost}'));
  });

  test('over Telnet the default port is its own, a given one is not', () {
    const telnet = SettingsSpec(protocol: ProtocolKind.telnet);
    final byDefault = inherits(
      own: telnet,
      prod: const SettingsSpec(port: 22),
      origins: const [FieldOrigin(field: 'port', origin: OriginKind.default_)],
    );
    expect(byDefault.value(es, 'port'), '23');
    final given = inherits(
      own: telnet,
      prod: const SettingsSpec(port: 22),
      origins: const [
        FieldOrigin(field: 'port', origin: OriginKind.group, groupId: 'prod'),
      ],
    );
    expect(given.value(es, 'port'), '22');
  });

  test('the identity chosen gives the rest, and not its own row', () async {
    final it = inherits(prod: const SettingsSpec(user: 'deploy'));
    await container.read(identitiesProvider.future);
    it.form
      ..setHere.add('identity')
      ..identity = IdentityChoice.use
      ..identityId = 'ops';
    // Not until it is asked for again.
    expect(it.value(es, 'user'), 'deploy');
    it.resolve('prod');
    expect(it.value(es, 'user'), 'ops');
    expect(it.origin(es, 'user'), es.fromIdentity('Operations'));
    expect(it.identityInForce, 'ops');
    expect(it.value(es, 'identity'), es.identityNone);
  });

  test('behind the lock it is as it was', () {
    final it = inherits(prod: const SettingsSpec(user: 'deploy'));
    core
      ..prod = const SettingsSpec(user: 'other')
      ..security = securityView(VaultPhase.locked);
    it.resolve('prod');
    expect(it.value(es, 'user'), 'deploy');
    core.security = securityView(VaultPhase.unlocked);
    it.resolve('prod');
    expect(it.value(es, 'user'), 'other');
  });

  test("over Telnet a host's snippet is not typed, and a group's may be", () {
    const prod = SettingsSpec(
      protocol: ProtocolKind.telnet,
      startupSnippet: 's1',
    );
    final host = inherits(prod: prod);
    expect(host.snippetUnused, isTrue);
    expect(host.startupRow, isTrue, reason: 'to take it away');
    host.form.take('startup_snippet', const SettingsSpec());
    expect(host.snippetUnused, isFalse);
    expect(host.startupRow, isTrue, reason: 'set here');
    expect(
      inherits(prod: const SettingsSpec(protocol: ProtocolKind.telnet))
          .startupRow,
      isFalse,
    );
    expect(inherits(prod: prod, isHost: false).snippetUnused, isFalse);
  });

  testWidgets('a section on its own: a click sets its row, with the focus', (
    tester,
  ) async {
    final it = inherits(
      prod: const SettingsSpec(protocol: ProtocolKind.telnet, port: 22),
      origins: const [FieldOrigin(field: 'port', origin: OriginKind.default_)],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: materialTheme(OwThemes.grafito),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('es'),
          home: Scaffold(
            body: ListenableBuilder(
              listenable: it.form,
              builder: (_, _) => AuthenticationSection(
                inheritance: it,
                onNewIdentity: () {},
                onEditIdentity: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Of the three, the one that Telnet has.
    expect(find.byKey(const ValueKey('setting.user')), findsNothing);
    expect(find.byKey(const ValueKey('setting.identity_files')), findsNothing);
    expect(it.rowContext('port'), isNotNull);
    expect(it.rowContext('user'), isNull);
    await tester.tap(find.byKey(const ValueKey('setting.port')));
    await tester.pumpAndSettle();
    expect(it.form.port.text, '23');
    expect(it.form.focus['port']!.hasFocus, isTrue);
  });
}
