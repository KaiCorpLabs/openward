// What a host brings from ~/.ssh/config or from another program is in its
// editor, to be seen and taken away: above all, that its server can use the
// user's keys (UI-108).

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/core/platform.dart';
import 'package:openward/hosts/editor/form.dart';
import 'package:openward/hosts/editor/settings_fields.dart';
import 'package:openward/l10n/l10n.dart';
import 'package:openward/src/rust/api/vault.dart';
import 'package:openward/ui/themes.dart';

import 'fakes.dart';
import 'lock_fakes.dart';

/// With a group that has settings of its own.
class _Core extends LockCore {
  _Core(this.fromGroup, this.fields);

  final SettingsSpec fromGroup;

  /// Those the group sets.
  final List<String> fields;

  @override
  InheritedView inherited({
    String? groupId,
    IdentityChoice? identity,
    required String identityId,
  }) => groupId == null
      ? const InheritedView(effective: SettingsSpec(), origins: [])
      : InheritedView(
          effective: fromGroup,
          origins: [
            for (final f in fields)
              FieldOrigin(field: f, origin: OriginKind.group, groupId: groupId),
          ],
        );
}

void main() {
  final es = lookupAppLocalizations(const Locale('es'));
  final colors = OwThemes.grafito.colors;

  /// The settings of a host in a group, as its editor shows them.
  Future<SettingsForm> show(
    WidgetTester tester,
    SettingsSpec own, {
    SettingsSpec group = const SettingsSpec(),
    List<String> groupSets = const [],
    ValueNotifier<String?>? groupId,
    bool isGroup = false,
  }) async {
    // Tall enough for all of them.
    tester.view.physicalSize = const Size(1280, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final form = SettingsForm(own);
    addTearDown(form.dispose);
    final inGroup = groupId ?? ValueNotifier('prod');
    addTearDown(inGroup.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: fakeContainer(_Core(group, groupSets)),
        child: MaterialApp(
          theme: materialTheme(OwThemes.grafito),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('es'),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ValueListenableBuilder(
                valueListenable: inGroup,
                builder: (_, group, _) => SettingsFields(
                  form: form,
                  hosts: const [],
                  groupId: group,
                  connectionTitle: 'Conexión',
                  system: isGroup ? null : const SizedBox(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return form;
  }

  Finder editor(String name) => find.byKey(ValueKey('settings.$name'));
  Finder inherited(String field) => find.byKey(ValueKey('setting.$field'));
  Finder reset(String field) => find.byKey(ValueKey('setting.$field.reset'));
  Color? noteColor(WidgetTester tester) =>
      tester.widget<Text>(editor('agentForwardNote')).style?.color;

  testWidgets('a forwarded agent is in view, and can be taken back', (
    tester,
  ) async {
    final form = await show(tester, const SettingsSpec(agentForward: true));
    expect(editor('agentForward'), findsOneWidget);
    expect(find.text(es.agentForwardNote), findsOneWidget);
    expect(noteColor(tester), colors.warn);
    await tester.tap(reset('agent_forward'));
    await tester.pumpAndSettle();
    expect(form.toSpec().agentForward, isNull);
    expect(inherited('agent_forward'), findsOneWidget);
    expect(noteColor(tester), colors.textMuted);
  });

  testWidgets("so is a group's, which a host can refuse", (tester) async {
    final form = await show(
      tester,
      const SettingsSpec(),
      group: const SettingsSpec(agentForward: true),
      groupSets: ['agent_forward'],
    );
    expect(
      find.descendant(
        of: inherited('agent_forward'),
        matching: find.text(es.fromGroup('Producción')),
      ),
      findsOneWidget,
    );
    expect(noteColor(tester), colors.warn);
    await tester.tap(inherited('agent_forward'));
    await tester.pumpAndSettle();
    expect(form.toSpec().agentForward, isTrue, reason: 'as it was');
    await tester.tap(editor('agentForward'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(es.no).last);
    await tester.pumpAndSettle();
    expect(form.toSpec().agentForward, isFalse);
    expect(noteColor(tester), colors.textMuted);
  });

  testWidgets('moved to a group that forwards it, it says so', (tester) async {
    final group = ValueNotifier<String?>(null);
    await show(
      tester,
      const SettingsSpec(),
      group: const SettingsSpec(agentForward: true),
      groupSets: ['agent_forward'],
      groupId: group,
    );
    expect(editor('agentForwardNote'), findsNothing, reason: 'folded');
    group.value = 'prod';
    await tester.pumpAndSettle();
    expect(noteColor(tester), colors.warn);
  });

  testWidgets('reached by SSH from now on, it says so once', (tester) async {
    for (final (own, group) in const [
      (
        SettingsSpec(protocol: ProtocolKind.telnet),
        SettingsSpec(agentForward: true),
      ),
      (
        SettingsSpec(protocol: ProtocolKind.serial, agentForward: true),
        SettingsSpec(),
      ),
      // Folded with something else set in it.
      (
        SettingsSpec(protocol: ProtocolKind.telnet, term: 'vt100'),
        SettingsSpec(agentForward: true),
      ),
    ]) {
      final form = await show(
        tester,
        own,
        group: group,
        groupSets: ['agent_forward'],
      );
      expect(editor('agentForwardNote'), findsNothing);
      if (own.term != null) await tester.tap(editor('advanced'));
      form.update(() => form.protocol = ProtocolKind.ssh);
      await tester.pumpAndSettle();
      expect(editor('agentForwardNote'), findsOneWidget);
      expect(noteColor(tester), colors.warn);
      // Folded by hand, it stays that way.
      await tester.tap(editor('advanced'));
      form.update(() => form.persistent = true);
      await tester.pumpAndSettle();
      expect(editor('agentForwardNote'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('without any of it, the rest stays folded', (tester) async {
    await show(tester, const SettingsSpec());
    expect(inherited('agent_forward'), findsNothing);
    await tester.tap(editor('advanced'));
    await tester.pumpAndSettle();
    for (final field in [
      'agent_forward',
      'identities_only',
      'certificate_files',
      'env',
      'term',
    ]) {
      expect(inherited(field), findsOneWidget, reason: field);
    }
  });

  const brought = SettingsSpec(
    certificateFiles: ['~/.ssh/ci-cert.pub'],
    identitiesOnly: true,
    agentForward: true,
    term: 'vt100',
    env: [EnvVar(name: 'LC_TOKEN', value: 'a=b')],
  );

  testWidgets('all that a host can bring is there', (tester) async {
    final form = await show(tester, brought);
    for (final name in [
      'agentForward',
      'identitiesOnly',
      'certificates',
      'env',
      'term',
    ]) {
      expect(editor(name), findsOneWidget, reason: name);
    }
    expect(find.text('LC_TOKEN=a=b'), findsOneWidget);
    await tester.enterText(editor('env'), '');
    await tester.enterText(editor('certificates'), '');
    final spec = form.toSpec();
    expect(spec.env, isEmpty);
    expect(spec.certificateFiles, isEmpty);
  });

  /// What has no row here is not lost when the rest is saved.
  void untouched(SettingsSpec spec) {
    expect(spec.certificateFiles, brought.certificateFiles);
    expect(spec.identitiesOnly, isTrue);
    expect(spec.agentForward, isTrue);
    expect(spec.env, brought.env);
  }

  testWidgets('Telnet has a terminal type, and nothing of keys', (
    tester,
  ) async {
    final form = await show(
      tester,
      SettingsSpec(
        protocol: ProtocolKind.telnet,
        certificateFiles: brought.certificateFiles,
        identitiesOnly: true,
        agentForward: true,
        term: 'vt100',
        env: brought.env,
      ),
    );
    expect(editor('term'), findsOneWidget);
    for (final name in [
      'agentForward',
      'agentForwardNote',
      'identitiesOnly',
      'certificates',
      'env',
    ]) {
      expect(editor(name), findsNothing, reason: name);
    }
    untouched(form.toSpec());
  });

  /// CX-111: it is not typed over Telnet, and that is not left folded.
  testWidgets('a Telnet host with a snippet on connect says it is not typed', (
    tester,
  ) async {
    const telnet = SettingsSpec(protocol: ProtocolKind.telnet);
    final form = await show(
      tester,
      const SettingsSpec(protocol: ProtocolKind.telnet, startupSnippet: 's1'),
    );
    expect(editor('startupSnippet'), findsOneWidget);
    expect(find.text(es.startupSnippetTelnet), findsOneWidget);
    expect(find.text(es.startupSnippetNote), findsNothing);
    // Taken away, there is nothing to say, nor to set.
    await tester.tap(reset('startup_snippet'));
    await tester.pumpAndSettle();
    expect(form.toSpec().startupSnippet, isNull);
    expect(inherited('startup_snippet'), findsNothing);
    expect(find.text(es.startupSnippetTelnet), findsNothing);
    await tester.pumpWidget(const SizedBox());

    // Its group's, the same.
    await show(
      tester,
      telnet,
      group: const SettingsSpec(startupSnippet: 's1'),
      groupSets: ['startup_snippet'],
    );
    expect(inherited('startup_snippet'), findsOneWidget);
    expect(find.text(es.startupSnippetTelnet), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    // A group's own is for those of its hosts that go by SSH.
    await show(tester, telnet, isGroup: true);
    await tester.tap(editor('advanced'));
    await tester.pumpAndSettle();
    expect(inherited('startup_snippet'), findsOneWidget);
    expect(find.text(es.startupSnippetTelnet), findsNothing);
  });

  testWidgets('a phone has no agent to forward', (tester) async {
    Device.debugMobile = true;
    addTearDown(() => Device.debugMobile = null);
    final form = await show(tester, brought);
    expect(editor('env'), findsOneWidget);
    expect(editor('agentForward'), findsNothing);
    expect(editor('agentForwardNote'), findsNothing);
    expect(editor('identitiesOnly'), findsNothing);
    await tester.enterText(editor('term'), 'xterm');
    expect(form.toSpec().term, 'xterm');
    untouched(form.toSpec());
  });

  testWidgets('a variable written wrong is said where it is', (tester) async {
    final form = await show(tester, const SettingsSpec());
    form.take('env', const SettingsSpec());
    form.env.text = 'LANG es_ES.UTF-8';
    await tester.pumpAndSettle();
    expect(editor('env'), findsNothing, reason: 'folded');
    form.problem.value = form.validate(es);
    await tester.pumpAndSettle();
    expect(find.text(es.envVarsInvalid), findsOneWidget);
    await tester.enterText(editor('env'), 'LANG=es_ES.UTF-8');
    await tester.pumpAndSettle();
    expect(find.text(es.envVarsInvalid), findsNothing);
    expect(form.validate(es), isNull);
  });
}
