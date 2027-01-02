// Each row of the connection settings: the protocol that shows it, the
// setting it saves, and the way back to what the group gives.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/hosts/editor/serial_fields.dart';
import 'package:vaelik/hosts/editors.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/src/rust/api/identities.dart';
import 'package:vaelik/src/rust/api/keychain.dart';
import 'package:vaelik/src/rust/api/snippets.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/ui/themes.dart';

import 'host_address_test.dart' show EditedHost, openEditor, saveEditor;
import 'phone.dart';

final _l = AppLocalizationsEs();

IdentityView _identity(String id) => IdentityView(
  id: id,
  rev: BigInt.one,
  spec: IdentitySpec(label: 'id-$id', user: id),
  keys: const [],
  groups: const [],
  hosts: const [],
  chooserIds: const [],
  hostCount: 0,
);

SshKey _key(String path) => SshKey(
  path: path,
  name: path.split(RegExp('[:/]')).last,
  encrypted: false,
  securityKey: false,
  hasPublic: true,
  certificate: false,
  usedBy: const [],
  damaged: false,
);

/// «web», whose group gives [fromGroup]; out of the group, nothing does.
class _Core extends EditedHost {
  _Core({super.settings, super.fromGroup, this.origins = const []}) {
    snippetList = [
      SnippetView(
        id: 's1',
        rev: BigInt.one,
        spec: const SnippetSpec(
          label: 'Hello',
          script: 'uptime',
          typeOnly: false,
        ),
        variables: const SnippetVariables(asked: [], builtins: []),
        requiresReview: false,
      ),
    ];
    keyList = [_key('~/.ssh/work'), _key('vault:abc')];
  }

  final List<FieldOrigin> origins;

  @override
  InheritedView inherited({
    String? groupId,
    IdentityChoice? identity,
    required String identityId,
  }) => groupId == 'prod'
      ? InheritedView(effective: fromGroup, origins: origins)
      : const InheritedView(effective: SettingsSpec(), origins: []);

  @override
  Future<List<IdentityView>> identities() async => [
    _identity('ops'),
    _identity('dev'),
  ];

  @override
  List<String> charsets() => const ['utf-8', 'iso-8859-1', 'cp437'];
}

/// All of `s` by name: its lists are compared by what is in them, which
/// its own `==` does not do.
Map<String, Object?> _all(SettingsSpec s) => {
  'user': s.user,
  'port': s.port,
  'identityFiles': s.identityFiles,
  'certificateFiles': s.certificateFiles,
  'identitiesOnly': s.identitiesOnly,
  'agent': s.agent,
  'agentSocket': s.agentSocket,
  'route': s.route,
  'jumps': s.jumps,
  'proxyCommand': s.proxyCommand,
  'proxy': s.proxy,
  'proxyHost': s.proxyHost,
  'proxyPort': s.proxyPort,
  'proxyUser': s.proxyUser,
  'keepaliveSecs': s.keepaliveSecs,
  'connectTimeoutSecs': s.connectTimeoutSecs,
  'agentForward': s.agentForward,
  'persistentSession': s.persistentSession,
  'term': s.term,
  'env': s.env,
  'hostKeyPolicy': s.hostKeyPolicy,
  'legacyHostKeys': s.legacyHostKeys,
  'identity': s.identity,
  'identityId': s.identityId,
  'environment': s.environment,
  'environmentName': s.environmentName,
  'environmentShort': s.environmentShort,
  'environmentColor': s.environmentColor,
  'readOsRelease': s.readOsRelease,
  'sessionLog': s.sessionLog,
  'protocol': s.protocol,
  'serial': s.serial,
  'mosh': s.mosh,
  'moshServer': s.moshServer,
  'encoding': s.encoding,
  'backspace': s.backspace,
  'terminalScheme': s.terminalScheme,
  'startupSnippet': s.startupSnippet,
};

Finder _named(String key) => find.byKey(ValueKey(key));

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.ensureVisible(what);
  await tester.pumpAndSettle();
  await tester.tap(what);
  await tester.pumpAndSettle();
}

typedef _Act = Future<void> Function(WidgetTester tester);

/// Chooses `text` in the menu `key`.
_Act _pick(String key, String text) => (tester) async {
  await _tap(tester, _named(key));
  // The menu is over the editor, and so the last.
  await tester.tap(find.text(text).last);
  await tester.pumpAndSettle();
};

_Act _type(String key, String text) => (tester) async {
  await tester.enterText(_named(key), text);
  await tester.pumpAndSettle();
};

/// In a field known by its hint.
_Act _typeIn(String hint, String text) => (tester) async {
  await tester.enterText(find.widgetWithText(TextField, hint), text);
  await tester.pumpAndSettle();
};

_Act _steps(List<_Act> acts) => (tester) async {
  for (final act in acts) {
    await act(tester);
  }
};

/// A row: what the group gives it and how that reads, what is done in its
/// control, and all that the host then sets. The group never gives the
/// default, nor what is chosen: a control that saves nothing would show.
typedef _Case = ({
  String field,
  String what,
  SettingsSpec group,
  String reads,
  _Act act,
  SettingsSpec saved,
});

const _groupLine = SerialLineSpec(
  baud: 19200,
  dataBits: 8,
  parity: ParityKind.none,
  stopBits: 1,
  flow: FlowKind.software,
);

final _cases = <_Case>[
  (
    field: 'protocol',
    what: 'SSH',
    group: const SettingsSpec(protocol: ProtocolKind.telnet),
    reads: 'Telnet',
    act: _pick('settings.protocol', 'SSH'),
    saved: const SettingsSpec(protocol: ProtocolKind.ssh),
  ),
  (
    field: 'serial',
    what: 'each of its menus',
    group: const SettingsSpec(
      protocol: ProtocolKind.serial,
      serial: _groupLine,
    ),
    reads: serialSummary(_l, _groupLine),
    act: _steps([
      _pick('serial.baud', _l.serialBaudUnit(115200)),
      _pick('serial.dataBits', '7'),
      _pick('serial.parity', _l.parityEven),
      _pick('serial.stopBits', '2'),
      _pick('serial.flow', _l.flowHardware),
    ]),
    saved: const SettingsSpec(
      serial: SerialLineSpec(
        baud: 115200,
        dataBits: 7,
        parity: ParityKind.even,
        stopBits: 2,
        flow: FlowKind.hardware,
      ),
    ),
  ),
  (
    field: 'identity',
    what: 'another',
    group: const SettingsSpec(identity: IdentityChoice.use, identityId: 'ops'),
    reads: 'id-ops',
    act: _pick('settings.identity.ops', 'id-dev'),
    saved: const SettingsSpec(identity: IdentityChoice.use, identityId: 'dev'),
  ),
  (
    field: 'identity',
    what: 'none',
    group: const SettingsSpec(identity: IdentityChoice.use, identityId: 'ops'),
    reads: 'id-ops',
    act: _pick('settings.identity.ops', _l.identityNone),
    saved: const SettingsSpec(identity: IdentityChoice.none),
  ),
  (
    field: 'user',
    what: 'a name',
    group: const SettingsSpec(user: 'deploy'),
    reads: 'deploy',
    act: _type('settings.user', ' admin '),
    saved: const SettingsSpec(user: 'admin'),
  ),
  (
    field: 'port',
    what: 'a number',
    group: const SettingsSpec(port: 2200),
    reads: '2200',
    act: _type('settings.port', '2222'),
    saved: const SettingsSpec(port: 2222),
  ),
  (
    field: 'identity_files',
    what: 'one per line',
    group: const SettingsSpec(identityFiles: ['~/.ssh/group']),
    reads: '~/.ssh/group',
    act: _type('settings.keys', '~/.ssh/a\n\n ~/.ssh/b '),
    saved: const SettingsSpec(identityFiles: ['~/.ssh/a', '~/.ssh/b']),
  ),
  (
    field: 'route',
    what: 'direct',
    group: const SettingsSpec(
      route: RouteKind.jump,
      jumps: [JumpSpec(address: 'bastion')],
    ),
    reads: _l.jumpVia('bastion'),
    act: _pick('settings.route', _l.routeDirect),
    saved: const SettingsSpec(route: RouteKind.direct),
  ),
  (
    field: 'route',
    what: 'a command',
    group: const SettingsSpec(
      route: RouteKind.jump,
      jumps: [JumpSpec(address: 'bastion')],
    ),
    reads: _l.jumpVia('bastion'),
    act: _steps([
      _pick('settings.route', 'ProxyCommand'),
      _typeIn('cloudflared access ssh --hostname %h', ' tool %h '),
    ]),
    saved: const SettingsSpec(
      route: RouteKind.command,
      proxyCommand: 'tool %h',
    ),
  ),
  (
    field: 'proxy',
    what: 'another server',
    group: const SettingsSpec(
      proxy: ProxyKind.http,
      proxyHost: 'proxy.example.com',
      proxyPort: 3128,
    ),
    reads: 'HTTP proxy.example.com:3128',
    act: _steps([
      _pick('settings.proxy', 'SOCKS5'),
      _type('settings.proxyHost', 'socks.example.com'),
      _type('settings.proxyPort', '1080'),
      _type('settings.proxyUser', 'ops'),
    ]),
    saved: const SettingsSpec(
      proxy: ProxyKind.socks5,
      proxyHost: 'socks.example.com',
      proxyPort: 1080,
      proxyUser: 'ops',
    ),
  ),
  (
    field: 'proxy',
    what: 'none',
    group: const SettingsSpec(
      proxy: ProxyKind.http,
      proxyHost: 'proxy.example.com',
      proxyPort: 3128,
      proxyUser: 'ops',
    ),
    reads: 'HTTP proxy.example.com:3128',
    act: _pick('settings.proxy', _l.proxyNone),
    saved: const SettingsSpec(proxy: ProxyKind.off),
  ),
  (
    field: 'host_key_policy',
    what: 'strict',
    group: const SettingsSpec(hostKeyPolicy: KeyPolicy.acceptNew),
    reads: _l.policyAcceptNew,
    act: _pick('settings.policy', _l.policyStrict),
    saved: const SettingsSpec(hostKeyPolicy: KeyPolicy.strict),
  ),
  (
    field: 'legacy_host_keys',
    what: 'no',
    group: const SettingsSpec(legacyHostKeys: true),
    reads: _l.legacyHostKeysOn,
    act: _pick('settings.legacyHostKeys', _l.legacyHostKeysOff),
    saved: const SettingsSpec(legacyHostKeys: false),
  ),
  (
    field: 'persistent_session',
    what: 'no',
    group: const SettingsSpec(persistentSession: true),
    reads: _l.persistentOn,
    act: _pick('settings.persistent', _l.persistentOff),
    saved: const SettingsSpec(persistentSession: false),
  ),
  (
    field: 'certificate_files',
    what: 'one per line',
    group: const SettingsSpec(certificateFiles: ['~/.ssh/group-cert.pub']),
    reads: '~/.ssh/group-cert.pub',
    act: _type('settings.certificates', '~/.ssh/a-cert.pub\n~/b-cert.pub'),
    saved: const SettingsSpec(
      certificateFiles: ['~/.ssh/a-cert.pub', '~/b-cert.pub'],
    ),
  ),
  (
    // Unlike the keys: none at all, and not the group's.
    field: 'certificate_files',
    what: 'none',
    group: const SettingsSpec(certificateFiles: ['~/.ssh/group-cert.pub']),
    reads: '~/.ssh/group-cert.pub',
    act: _type('settings.certificates', ''),
    saved: const SettingsSpec(certificateFiles: []),
  ),
  (
    field: 'mosh',
    what: 'off',
    group: const SettingsSpec(mosh: true),
    reads: _l.moshOn,
    act: _pick('settings.mosh', _l.moshOff),
    saved: const SettingsSpec(mosh: false),
  ),
  (
    field: 'mosh_server',
    what: 'a path',
    group: const SettingsSpec(mosh: true, moshServer: '/opt/group/mosh-server'),
    reads: '/opt/group/mosh-server',
    act: _type('settings.moshServer', '/opt/bin/mosh-server'),
    saved: const SettingsSpec(moshServer: '/opt/bin/mosh-server'),
  ),
  (
    field: 'session_log',
    what: 'no',
    group: const SettingsSpec(sessionLog: true),
    reads: _l.sessionLogOn,
    act: _pick('settings.sessionLog', _l.sessionLogOff),
    saved: const SettingsSpec(sessionLog: false),
  ),
  (
    field: 'encoding',
    what: 'another',
    group: const SettingsSpec(encoding: 'cp437'),
    reads: 'CP437 (IBM PC)',
    act: _pick('settings.encoding', 'Latin-1 (ISO-8859-1)'),
    saved: const SettingsSpec(encoding: 'iso-8859-1'),
  ),
  (
    field: 'backspace',
    what: 'DEL',
    group: const SettingsSpec(backspace: BackspaceKind.controlH),
    reads: _l.backspaceControlH,
    act: _pick('settings.backspace', _l.backspaceDelete),
    saved: const SettingsSpec(backspace: BackspaceKind.delete),
  ),
  (
    field: 'terminal_scheme',
    what: "the app's",
    group: const SettingsSpec(terminalScheme: 'solarized-dark'),
    reads: 'Solarized Dark',
    act: _pick('settings.terminalScheme', _l.terminalSchemeApp),
    saved: const SettingsSpec(terminalScheme: ''),
  ),
  (
    field: 'startup_snippet',
    what: 'none',
    group: const SettingsSpec(startupSnippet: 's1'),
    reads: 'Hello',
    act: _pick('settings.startupSnippet', _l.startupSnippetNone),
    saved: const SettingsSpec(startupSnippet: ''),
  ),
  (
    field: 'term',
    what: 'another',
    group: const SettingsSpec(term: 'vt220'),
    reads: 'vt220',
    act: _type('settings.term', 'linux'),
    saved: const SettingsSpec(term: 'linux'),
  ),
  (
    field: 'env',
    what: 'one per line',
    group: const SettingsSpec(
      env: [EnvVar(name: 'LANG', value: 'C')],
    ),
    reads: 'LANG=C',
    act: _type('settings.env', 'A=1\nB=x=y'),
    saved: const SettingsSpec(
      env: [
        EnvVar(name: 'A', value: '1'),
        EnvVar(name: 'B', value: 'x=y'),
      ],
    ),
  ),
  (
    field: 'keepalive_secs',
    what: 'never',
    group: const SettingsSpec(keepaliveSecs: 60),
    reads: _l.keepaliveEvery(60, 120),
    act: _pick('settings.keepalive', _l.keepaliveOff),
    saved: const SettingsSpec(keepaliveSecs: 0),
  ),
  (
    field: 'connect_timeout_secs',
    what: 'another',
    group: const SettingsSpec(connectTimeoutSecs: 60),
    reads: _l.connectTimeoutAfter(60),
    act: _pick('settings.connectTimeout', _l.connectTimeoutAfter(5)),
    saved: const SettingsSpec(connectTimeoutSecs: 5),
  ),
  (
    field: 'agent',
    what: 'none',
    group: const SettingsSpec(
      agent: AgentKind.socket,
      agentSocket: '/run/group.sock',
    ),
    reads: '/run/group.sock',
    act: _pick('settings.agent', _l.agentNone),
    saved: const SettingsSpec(agent: AgentKind.off),
  ),
  (
    field: 'agent',
    what: 'a socket',
    group: const SettingsSpec(agent: AgentKind.off),
    reads: _l.agentNone,
    act: _steps([
      _pick('settings.agent', _l.agentSocket),
      _typeIn(agentSocketExample, '/run/agent.sock'),
    ]),
    saved: const SettingsSpec(
      agent: AgentKind.socket,
      agentSocket: '/run/agent.sock',
    ),
  ),
  (
    field: 'agent_forward',
    what: 'no',
    group: const SettingsSpec(agentForward: true),
    reads: _l.yes,
    act: _pick('settings.agentForward', _l.no),
    saved: const SettingsSpec(agentForward: false),
  ),
  (
    field: 'identities_only',
    what: 'no',
    group: const SettingsSpec(identitiesOnly: true),
    reads: _l.yes,
    act: _pick('settings.identitiesOnly', _l.no),
    saved: const SettingsSpec(identitiesOnly: false),
  ),
  (
    field: 'read_os_release',
    what: 'no',
    group: const SettingsSpec(readOsRelease: true),
    reads: _l.readOsReleaseOn,
    act: _pick('settings.osRelease', _l.readOsReleaseOff),
    saved: const SettingsSpec(readOsRelease: false),
  ),
];

/// The rows each protocol has before «Advanced» is opened, and those that
/// it then adds.
const _rows = <ProtocolKind, (Set<String>, Set<String>)>{
  ProtocolKind.ssh: (
    {
      'environment',
      'protocol',
      'identity',
      'user',
      'port',
      'identity_files',
      'route',
      'read_os_release',
    },
    {
      'proxy',
      'host_key_policy',
      'legacy_host_keys',
      'persistent_session',
      'certificate_files',
      'mosh',
      'session_log',
      'encoding',
      'backspace',
      'terminal_scheme',
      'startup_snippet',
      'term',
      'env',
      'keepalive_secs',
      'connect_timeout_secs',
      'agent',
      'agent_forward',
      'identities_only',
    },
  ),
  ProtocolKind.telnet: (
    {'environment', 'protocol', 'port', 'route'},
    {
      'proxy',
      'session_log',
      'encoding',
      'backspace',
      'terminal_scheme',
      'term',
      'connect_timeout_secs',
    },
  ),
  ProtocolKind.serial: (
    {'environment', 'protocol', 'serial'},
    {
      'session_log',
      'encoding',
      'backspace',
      'terminal_scheme',
      'startup_snippet',
    },
  ),
};

/// The rows on show, when none is set here.
Set<String> _shown(WidgetTester tester) => {
  for (final w in tester.widgetList(
    find.byWidgetPredicate(
      (w) => switch (w.key) {
        ValueKey(:final String value) => value.startsWith('setting.'),
        _ => false,
      },
    ),
  ))
    (w.key! as ValueKey<String>).value.substring('setting.'.length),
};

/// [openEditor], on a tablet: the same rows, less what it cannot do.
Future<void> _openOnTablet(WidgetTester tester, EditedHost core) async {
  Device.debugMobile = true;
  late BuildContext root;
  late WidgetRef ref;
  await startPhone(
    tester,
    phoneContainer(core),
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
  unawaited(showHostEditor(root, ref, id: 'web'));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(initPhone);

  final advanced = _named('settings.advanced');
  final forwardNote = _named('settings.agentForwardNote');

  group('the rows of', () {
    for (final MapEntry(key: protocol, value: (folded, more))
        in _rows.entries) {
      testWidgets(protocol.name, (tester) async {
        final core = _Core(fromGroup: SettingsSpec(protocol: protocol));
        await openEditor(tester, core);
        expect(_shown(tester), folded);
        await _tap(tester, advanced);
        expect(_shown(tester), {...folded, ...more});
        await _tap(tester, advanced);
        expect(_shown(tester), folded);
        await endPhone(tester);
      });
    }

    testWidgets('a tablet, less what it has not, which is kept', (
      tester,
    ) async {
      const settings = SettingsSpec(
        mosh: true,
        agent: AgentKind.off,
        agentForward: true,
        identitiesOnly: true,
      );
      final core = _Core(settings: settings);
      await _openOnTablet(tester, core);
      await _tap(tester, advanced);
      final (folded, more) = _rows[ProtocolKind.ssh]!;
      expect(
        _shown(tester),
        {
          ...folded,
          ...more,
        }.difference({'mosh', 'agent', 'agent_forward', 'identities_only'}),
      );
      expect(_named('settings.mosh'), findsNothing);
      expect(_named('settings.agentForward'), findsNothing);
      await saveEditor(tester);
      expect(core.kept, isNotNull);
      expect(_all(core.kept!.settings), _all(settings));
      await endPhone(tester);
    });

    // The mark has its own tests (environment_test.dart).
    test('the table below: all of them', () {
      expect(
        {for (final c in _cases) c.field},
        {
          for (final (folded, more) in _rows.values) ...{...folded, ...more},
          // Only with Mosh on.
          'mosh_server',
        }..remove('environment'),
      );
    });
  });

  group('set here, saved and inherited again:', () {
    for (final c in _cases) {
      testWidgets('${c.field}, ${c.what}', (tester) async {
        final row = _named('setting.${c.field}');
        final inherited = find.descendant(
          of: row,
          matching: find.text(c.reads),
        );
        Future<void> unfold() async {
          if (row.evaluate().isEmpty) await _tap(tester, advanced);
        }

        final first = _Core(fromGroup: c.group);
        await openEditor(tester, first);
        await unfold();
        expect(inherited, findsOneWidget);
        await _tap(tester, row);
        expect(row, findsNothing);
        await c.act(tester);
        await saveEditor(tester);
        expect(first.kept, isNotNull);
        final saved = first.kept!.settings;
        expect(_all(saved), _all(c.saved));
        await endPhone(tester);

        // Opened again as it was saved.
        final second = _Core(settings: saved, fromGroup: c.group);
        await openEditor(tester, second);
        expect(row, findsNothing);
        await _tap(tester, _named('setting.${c.field}.reset'));
        await unfold();
        expect(inherited, findsOneWidget);
        await saveEditor(tester);
        expect(second.kept, isNotNull);
        expect(_all(second.kept!.settings), _all(const SettingsSpec()));
        await endPhone(tester);
      });
    }
  });

  testWidgets("over Telnet, the port nobody set is Telnet's own", (
    tester,
  ) async {
    final core = _Core(
      fromGroup: const SettingsSpec(protocol: ProtocolKind.telnet, port: 22),
      origins: const [FieldOrigin(field: 'port', origin: OriginKind.default_)],
    );
    await openEditor(tester, core);
    final port = _named('setting.port');
    expect(
      find.descendant(of: port, matching: find.text('23')),
      findsOneWidget,
    );
    await _tap(tester, port);
    await saveEditor(tester);
    expect(core.kept?.settings.port, 23);
    await endPhone(tester);
  });

  group('the agent forwarded by the group', () {
    final colors = OwThemes.grafito.colors;
    Color? color(WidgetTester tester) =>
        tester.widget<Text>(forwardNote).style?.color;
    const forwards = SettingsSpec(agentForward: true);

    testWidgets('warns as one set here does', (tester) async {
      await openEditor(tester, _Core(fromGroup: forwards));
      // With «Advanced» not opened by hand.
      expect(forwardNote, findsOneWidget);
      expect(color(tester), colors.warn);
      await _tap(tester, _named('setting.agent_forward'));
      await _pick('settings.agentForward', _l.no)(tester);
      expect(color(tester), colors.textMuted);
      await _tap(tester, _named('setting.agent_forward.reset'));
      expect(color(tester), colors.warn);
      await endPhone(tester);
    });

    testWidgets('warns as soon as the host is put in it', (tester) async {
      await openEditor(tester, _Core(fromGroup: forwards), id: null);
      expect(forwardNote, findsNothing);
      await _tap(tester, _named('host.group'));
      await _tap(tester, _named('picker.row.Producción'));
      expect(forwardNote, findsOneWidget);
      expect(color(tester), colors.warn);
      await endPhone(tester);
    });

    testWidgets('can be folded, and stays so', (tester) async {
      await openEditor(tester, _Core(fromGroup: forwards));
      await _tap(tester, advanced);
      expect(forwardNote, findsNothing);
      await _tap(tester, _named('setting.user'));
      expect(_named('settings.user'), findsOneWidget);
      expect(forwardNote, findsNothing);
      await endPhone(tester);
    });

    testWidgets('says nothing over Telnet, which has none', (tester) async {
      final core = _Core(
        settings: const SettingsSpec(protocol: ProtocolKind.telnet),
        fromGroup: forwards,
      );
      await openEditor(tester, core);
      expect(_named('setting.term'), findsNothing);
      await _tap(tester, advanced);
      expect(_named('setting.term'), findsOneWidget);
      expect(forwardNote, findsNothing);
      await endPhone(tester);
    });
  });

  testWidgets("a key picked goes once, after the group's", (tester) async {
    final core = _Core(
      fromGroup: const SettingsSpec(identityFiles: ['~/.ssh/group']),
    );
    await openEditor(tester, core);
    await _tap(tester, _named('setting.identity_files'));
    String typed() =>
        tester.widget<TextField>(_named('settings.keys')).controller!.text;
    for (final path in ['~/.ssh/work', 'vault:abc', '~/.ssh/work']) {
      await _tap(tester, _named('settings.pickKey'));
      await _tap(tester, _named('sshKey.pick.$path'));
    }
    const all = ['~/.ssh/group', '~/.ssh/work', 'vault:abc'];
    expect(typed(), all.join('\n'));
    // Cancelled, it is as it was.
    await _tap(tester, _named('settings.pickKey'));
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(_l.cancel),
      ),
    );
    await tester.pumpAndSettle();
    expect(typed(), all.join('\n'));
    await saveEditor(tester);
    expect(core.kept?.settings.identityFiles, all);
    await endPhone(tester);
  });
}
