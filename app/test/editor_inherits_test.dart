// What the host editor inherits, up to date with its group, its identity and
// the vault, however seldom it asks for it.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/hosts/editor/form.dart' show SettingsForm;
import 'package:vaelik/hosts/editor/settings_fields.dart';
import 'package:vaelik/hosts/editors.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/ui/themes.dart';

import 'fakes.dart' show securityView;
import 'lock_fakes.dart';
import 'phone.dart';

class _Core extends LockCore {
  /// What the group «prod» gives.
  SettingsSpec prod = const SettingsSpec(protocol: ProtocolKind.telnet);

  @override
  InheritedView inherited({
    String? groupId,
    IdentityChoice? identity,
    required String identityId,
  }) {
    // An error with the vault locked.
    super.inherited(
      groupId: groupId,
      identity: identity,
      identityId: identityId,
    );
    return InheritedView(
      effective: identity == IdentityChoice.use
          ? SettingsSpec(user: 'user-of-$identityId')
          : groupId == 'prod'
          ? prod
          : const SettingsSpec(),
      origins: [
        if (groupId == 'prod' && prod.user != null)
          const FieldOrigin(
            field: 'user',
            origin: OriginKind.group,
            groupId: 'prod',
          ),
      ],
    );
  }
}

void main() {
  setUpAll(initPhone);

  late _Core core;
  setUp(() {
    Device.debugMobile = false;
    core = _Core();
  });

  final telnet = find.byKey(const ValueKey('settings.telnetNote'));

  /// The editor of the host [id]: «web» is in the group, «db» in none.
  Future<SettingsForm> open(WidgetTester tester, String id) async {
    late BuildContext root;
    late WidgetRef ref;
    await startPhone(
      tester,
      phoneContainer(core),
      // Tall enough for all of it.
      size: const Size(1280, 4000),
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
    return tester.widget<SettingsFields>(find.byType(SettingsFields)).form;
  }

  testWidgets('a group gives its own as soon as it is chosen', (tester) async {
    await open(tester, 'db');
    expect(telnet, findsNothing);
    await tester.tap(find.byKey(const ValueKey('host.group')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Producción').last);
    await tester.pumpAndSettle();
    expect(telnet, findsOneWidget);
    await endPhone(tester);
  });

  testWidgets('a group changed elsewhere is seen at the next change', (
    tester,
  ) async {
    final form = await open(tester, 'web');
    expect(telnet, findsOneWidget);
    core.prod = const SettingsSpec();
    form.update(() {});
    await tester.pump();
    expect(telnet, findsNothing);
    await endPhone(tester);
  });

  testWidgets('an identity gives its own as soon as it is chosen', (
    tester,
  ) async {
    final form = await open(tester, 'db');
    expect(find.text('user-of-ops'), findsNothing);
    form.update(() {
      form.setHere.add('identity');
      form.identity = IdentityChoice.use;
      form.identityId = 'ops';
    });
    await tester.pump();
    expect(find.text('user-of-ops'), findsOneWidget);
    form.drop('identity');
    await tester.pump();
    expect(find.text('user-of-ops'), findsNothing);
    await endPhone(tester);
  });

  testWidgets('the chosen identity is on a fill where its note reads', (
    tester,
  ) async {
    final form = await open(tester, 'db');
    form.update(() {
      form.setHere.add('identity');
      form.identity = IdentityChoice.none;
    });
    await tester.pumpAndSettle();
    final menu = find.byKey(const ValueKey('settings.identity.'));
    await tester.ensureVisible(menu);
    await tester.tap(menu);
    await tester.pumpAndSettle();
    final row = tester.widget<Ink>(
      find
          .ancestor(
            of: find.text(AppLocalizationsEs().identityNoneNote),
            matching: find.byType(Ink),
          )
          .first,
    );
    expect(
      (row.decoration! as BoxDecoration).color,
      OwThemes.grafito.colors.selected,
    );
    await endPhone(tester);
  });

  testWidgets('drawn with the vault locked, it is as it was', (tester) async {
    final form = await open(tester, 'web');
    core.security = securityView(VaultPhase.locked);
    form.update(() {});
    await tester.pump();
    expect(telnet, findsOneWidget);
    await endPhone(tester);
  });

  final l = AppLocalizationsEs();

  /// The row of the user that the group gives, the group being [name].
  Future<RenderParagraph> originFrom(WidgetTester tester, String name) async {
    core
      ..prod = const SettingsSpec(user: 'deploy')
      ..groupList = [GroupView(id: 'prod', name: name)];
    await open(tester, 'web');
    return tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.byKey(const ValueKey('setting.user')),
        matching: find.text(l.fromGroup(name)),
      ),
    );
  }

  testWidgets('where a value comes from is read whole, in two lines', (
    tester,
  ) async {
    final origin = await originFrom(tester, 'Producción Europa Occidental');
    expect(origin.didExceedMaxLines, isFalse);
    await endPhone(tester);
  });

  testWidgets('a longer origin is whole in the hint of its row', (
    tester,
  ) async {
    final name = 'Producción de ${'Europa Occidental ' * 6}y más';
    final origin = await originFrom(tester, name);
    expect(origin.didExceedMaxLines, isTrue);
    expect(
      find.byTooltip('${l.fromGroup(name)}. ${l.setHereHint}'),
      findsOneWidget,
    );
    await endPhone(tester);
  });
}
