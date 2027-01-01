import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/settings.dart' show Language;
import 'package:vaelik/hosts/editor/form.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/src/rust/api/vault.dart';

import 'address_fake.dart';

void main() {
  setUpAll(initAddresses);

  final l = stringsFor(Language.en);

  test('set here or inherited: taken from what it would inherit, and '
      'given back', () {
    final f = SettingsForm(const SettingsSpec(user: 'deploy'));
    addTearDown(f.dispose);
    expect(f.setHere, {'user'});
    expect(f.user.text, 'deploy');

    const inherited = SettingsSpec(
      port: 2222,
      route: RouteKind.jump,
      jumps: [JumpSpec(address: 'bastion.example.com', port: 22)],
      environment: EnvironmentKind.mark,
      environmentName: 'Producción',
      environmentShort: 'prod',
      environmentColor: 'red',
    );
    f
      ..take('port', inherited)
      ..take('route', inherited)
      ..take('environment', inherited);
    expect(f.port.text, '2222');
    expect(f.jumps.single.address, 'bastion.example.com');
    expect(f.envMark?.name, 'Producción');

    final spec = f.toSpec();
    expect(spec.user, 'deploy');
    expect(spec.port, 2222);
    expect(spec.route, RouteKind.jump);
    expect(spec.jumps, hasLength(1));
    expect(spec.environment, EnvironmentKind.mark);
    expect(spec.environmentShort, 'prod');
    expect(spec.proxyCommand, '', reason: 'only with a command route');

    f
      ..drop('user')
      ..drop('environment');
    expect(f.toSpec().user, isNull);
    expect(f.toSpec().environment, isNull);
    expect(f.envMark, isNull);
  });

  /// The protocol and the port's settings are fields like the rest: an
  /// imported Telnet host edited here stays Telnet.
  test('the protocol and a serial line, kept and inherited', () {
    final telnet = SettingsForm(
      const SettingsSpec(protocol: ProtocolKind.telnet),
    );
    addTearDown(telnet.dispose);
    expect(telnet.toSpec().protocol, ProtocolKind.telnet);
    expect(telnet.toSpec().serial, isNull);

    final f = SettingsForm(const SettingsSpec());
    addTearDown(f.dispose);
    const fromGroup = SettingsSpec(
      protocol: ProtocolKind.serial,
      serial: SerialLineSpec(
        baud: 115200,
        dataBits: 8,
        parity: ParityKind.none,
        stopBits: 1,
        flow: FlowKind.none,
      ),
    );
    expect(f.protocolWith(fromGroup), ProtocolKind.serial);
    expect(f.protocolWith(const SettingsSpec()), ProtocolKind.ssh);
    f.take('serial', fromGroup);
    expect(f.toSpec().serial?.baud, 115200);
    expect(f.toSpec().protocol, isNull, reason: 'still inherited');
    f.take('protocol', const SettingsSpec());
    expect(f.toSpec().protocol, ProtocolKind.ssh);
    expect(f.protocolWith(fromGroup), ProtocolKind.ssh, reason: 'its own');
    f.drop('serial');
    expect(f.toSpec().serial, isNull);
  });

  test('Mosh, and where its server is, set here or inherited', () {
    final f = SettingsForm(const SettingsSpec(mosh: true));
    addTearDown(f.dispose);
    expect(f.setHere, contains('mosh'));
    expect(f.toSpec().mosh, isTrue);
    expect(f.toSpec().moshServer, isNull);
    f.take('mosh_server', const SettingsSpec());
    expect(f.moshServer.text, 'mosh-server');
    f.moshServer.text = '/opt/homebrew/bin/mosh-server';
    expect(f.toSpec().moshServer, '/opt/homebrew/bin/mosh-server');
    f
      ..drop('mosh')
      ..drop('mosh_server');
    expect(f.toSpec().mosh, isNull);
    expect(f.toSpec().moshServer, isNull);
  });

  test('the character set, Backspace and the colors, here or inherited', () {
    final f = SettingsForm(const SettingsSpec(encoding: 'cp437'));
    addTearDown(f.dispose);
    expect(f.setHere, contains('encoding'));
    expect(f.toSpec().encoding, 'cp437');
    expect(f.toSpec().backspace, isNull);
    f
      ..take('backspace', const SettingsSpec())
      ..take('terminal_scheme', const SettingsSpec(terminalScheme: 'nord'));
    expect(f.toSpec().backspace, BackspaceKind.delete);
    expect(f.toSpec().terminalScheme, 'nord');
    f.update(() => f.backspace = BackspaceKind.controlH);
    // The app's own colors over a group's scheme: empty, but set here.
    f.update(() => f.terminalScheme = '');
    expect(f.toSpec().backspace, BackspaceKind.controlH);
    expect(f.toSpec().terminalScheme, '');
    f
      ..drop('encoding')
      ..drop('backspace')
      ..drop('terminal_scheme');
    expect(f.toSpec().encoding, isNull);
    expect(f.toSpec().backspace, isNull);
    expect(f.toSpec().terminalScheme, isNull);
  });

  /// `ForwardAgent`, `SetEnv`… of a file, or a group's: fields like the rest.
  test('what an imported host brought can be seen, changed and dropped', () {
    const fields = [
      'certificate_files',
      'identities_only',
      'agent_forward',
      'term',
      'env',
    ];
    const brought = SettingsSpec(
      certificateFiles: ['~/.ssh/ci-cert.pub', '~/.ssh/ops-cert.pub'],
      identitiesOnly: true,
      agentForward: true,
      term: 'vt100',
      env: [EnvVar(name: 'LANG', value: 'es_ES.UTF-8')],
    );
    final f = SettingsForm(brought);
    addTearDown(f.dispose);
    expect(f.setHere, fields.toSet());
    expect(f.certificates.text, '~/.ssh/ci-cert.pub\n~/.ssh/ops-cert.pub');
    expect(f.toSpec().certificateFiles, brought.certificateFiles);
    expect(f.toSpec().identitiesOnly, isTrue);
    expect(f.toSpec().agentForward, isTrue);
    expect(f.toSpec().term, 'vt100');
    expect(f.toSpec().env, brought.env);

    final before = f.signature;
    f.update(() => f.agentForward = false);
    expect(f.signature, isNot(before));
    f.certificates.text = ' ~/.ssh/ci-cert.pub \n\n';
    f.env.text = 'LANG=C\nEDITOR=vi';
    expect(f.toSpec().agentForward, isFalse);
    expect(f.toSpec().certificateFiles, ['~/.ssh/ci-cert.pub']);
    expect(f.toSpec().env, const [
      EnvVar(name: 'LANG', value: 'C'),
      EnvVar(name: 'EDITOR', value: 'vi'),
    ]);

    fields.forEach(f.drop);
    expect(f.setHere, isEmpty);
    expect(f.toSpec(), const SettingsSpec());

    // Taken from what it would inherit, and from the defaults.
    for (final field in fields) {
      f.take(field, brought);
    }
    expect(f.toSpec().certificateFiles, brought.certificateFiles);
    expect(f.toSpec().env, brought.env);
    expect(f.toSpec().agentForward, isTrue);
    for (final field in fields) {
      f.take(field, const SettingsSpec());
    }
    expect(f.toSpec().term, 'xterm-256color');
    expect(f.toSpec().agentForward, isFalse);
    expect(f.toSpec().identitiesOnly, isFalse);
    // Empty is none, over a group's; a terminal without a type inherits.
    expect(f.toSpec().certificateFiles, isEmpty);
    expect(f.toSpec().env, isEmpty);
    f.term.text = ' ';
    expect(f.toSpec().term, isNull);
  });

  test('variables as text', () {
    expect(envText(null), '');
    expect(parseEnv(''), isEmpty);
    expect(parseEnv(' LANG = C \r\n\n  \nOPTS=a=b=\nEMPTY='), const [
      EnvVar(name: 'LANG', value: ' C '),
      EnvVar(name: 'OPTS', value: 'a=b='),
      EnvVar(name: 'EMPTY', value: ''),
    ]);
    expect(parseEnv('A=1\nB=2\nA=3'), const [
      EnvVar(name: 'A', value: '3'),
      EnvVar(name: 'B', value: '2'),
    ]);
    expect(parseEnv('LANG'), isNull);
    expect(parseEnv('=C'), isNull);
    expect(parseEnv('MY LANG=C'), isNull);

    // One that does not fit in a line stays as it was while nobody edits it.
    const banner = [EnvVar(name: 'BANNER', value: 'one\ntwo')];
    final f = SettingsForm(const SettingsSpec(env: banner));
    addTearDown(f.dispose);
    f.user.text = 'deploy';
    expect(f.validate(l), isNull);
    expect(f.toSpec().env, banner);
    f.env.text = '${f.env.text} ';
    expect(f.validate(l), (field: 'env', text: l.envVarSpills('BANNER')));
    f.drop('env');
    expect(f.validate(l), isNull);
    expect(f.toSpec().env, isNull);
  });

  test('a variable with a line break is not split nor lost in silence', () {
    const lang = EnvVar(name: 'LANG', value: 'C');
    for (final value in ['one\ntwo', 'one\nB=2', 'one\r\nB=2', 'one\n']) {
      final vars = [EnvVar(name: 'BANNER', value: value), lang];
      final group = SettingsSpec(env: vars);
      for (final (from, form) in [
        ('its own', SettingsForm(group)),
        ("its group's", SettingsForm(const SettingsSpec())..take('env', group)),
      ]) {
        addTearDown(form.dispose);
        final why = '$from: $value';
        expect(form.validate(l), isNull, reason: why);
        expect(form.toSpec().env, vars, reason: why);

        // Another one is changed: this one does not fit as text.
        form.env.text = form.env.text.replaceFirst('LANG=C', 'LANG=es');
        expect(form.validate(l)?.field, 'env', reason: why);
        // Nor with its first line changed, and the rest of it still there.
        final whole = form.env.text;
        form.env.text = whole.replaceFirst('=one', '=uno');
        expect(form.validate(l)?.field, 'env', reason: why);

        // Taken away, the rest is saved.
        form.env.text = whole.substring(whole.indexOf('LANG'));
        expect(form.validate(l), isNull, reason: why);
        expect(form.toSpec().env, const [
          EnvVar(name: 'LANG', value: 'es'),
        ], reason: why);
      }
    }
  });

  /// Each line of it would do as a variable of its own.
  test('nor is one renamed, or changed in another of its lines', () {
    const lang = EnvVar(name: 'LANG', value: 'C');
    const banner = EnvVar(name: 'BANNER', value: 'one\nB=2');
    const group = SettingsSpec(env: [banner, lang]);
    for (final form in [
      SettingsForm(group),
      SettingsForm(const SettingsSpec())..take('env', group),
    ]) {
      addTearDown(form.dispose);
      for (final text in [
        'MOTD=one\nB=2\nLANG=C',
        'BANNER=one\nB=3\nLANG=C',
        'BANNER=one\nLANG=C',
        'B=2\nLANG=C',
      ]) {
        form.env.text = text;
        expect(form.validate(l), (
          field: 'env',
          text: l.envVarSpills('BANNER'),
        ), reason: text);
      }
      form.env.text = 'LANG=C';
      expect(form.validate(l), isNull);
      expect(form.toSpec().env, const [lang]);
    }

    // A line of it that is also another one is that one's.
    final form = SettingsForm(
      const SettingsSpec(
        env: [
          EnvVar(name: 'BANNER', value: 'one\nLANG=C'),
          lang,
        ],
      ),
    );
    addTearDown(form.dispose);
    form.env.text = 'MOTD=one\nLANG=C\nLANG=C';
    expect(form.validate(l)?.field, 'env');
    form.env.text = 'LANG=C';
    expect(form.validate(l), isNull);
    expect(form.toSpec().env, const [lang]);
  });

  test('what stops it from saving, on its field', () {
    final f = SettingsForm(const SettingsSpec());
    addTearDown(f.dispose);
    expect(f.validate(l), isNull);

    f.take('port', const SettingsSpec());
    f.port.text = '70000';
    expect(f.validate(l)?.field, 'port');
    f.port.text = '22';
    expect(f.validate(l), isNull);

    f.take('route', const SettingsSpec());
    f.update(() => f.route = RouteKind.command);
    expect(f.validate(l)?.field, 'command');
    f.command.text = 'nc %h %p';
    expect(f.validate(l), isNull);
    f.update(() => f.route = RouteKind.jump);
    expect(f.validate(l)?.field, 'route', reason: 'a jump route needs a jump');
    f.drop('route');

    f.take('proxy', const SettingsSpec());
    f.update(() => f.proxy = ProxyKind.socks5);
    expect(f.validate(l)?.field, 'proxy');
    f.proxyHost.text = 'proxy.example.com';
    f.proxyPort.text = '1080';
    expect(f.validate(l), isNull);
    expect(f.toSpec().proxyPort, 1080);

    f.take('environment', const SettingsSpec());
    f.setEnv(const EnvironmentView(name: ' ', short: '', color: 'red'));
    expect(f.validate(l)?.field, 'environment');

    // The problem goes once its field is typed in.
    f.problem.value = f.validate(l);
    expect(f.errorOn('environment'), isNotNull);
    f.edited('environment');
    expect(f.errorOn('environment'), isNull);
  });

  test('a jump typed and not added goes with the rest', () {
    final f = SettingsForm(const SettingsSpec(route: RouteKind.jump));
    addTearDown(f.dispose);
    expect(f.takeJump(), isTrue, reason: 'nothing typed');
    expect(f.validate(l)?.field, 'route');
    f.point(f.validate(l));

    f.jumpAddress.text = 'bastion:port';
    expect(f.takeJump(), isFalse);
    expect(f.jumpAddress.text, 'bastion:port');
    expect(f.validate(l), (field: 'jump', text: l.jumpInvalid));
    expect(
      f.validate(l, protocol: ProtocolKind.serial),
      isNull,
      reason: 'it has no row there',
    );

    f.jumpAddress.text = 'ops@bastion:2222';
    expect(f.takeJump(), isTrue);
    expect(f.jumpAddress.text, isEmpty);
    expect(f.errorOn('route'), isNull, reason: 'it has one now');
    expect(f.validate(l), isNull);
    expect(f.toSpec().jumps, const [
      JumpSpec(address: 'bastion', user: 'ops', port: 2222),
    ]);

    // Nor is it kept for when the route is set here again.
    f.jumpAddress.text = 'bastion:port';
    f.drop('route');
    expect(f.jumpAddress.text, isEmpty);
    expect(f.validate(l), isNull);
  });

  test('a problem goes with its setting, and can be shown again', () {
    final f = SettingsForm(const SettingsSpec(route: RouteKind.command));
    addTearDown(f.dispose);
    final found = f.validate(l);
    expect(found?.field, 'command');
    var shown = 0;
    f.problem.addListener(() {
      if (f.problem.value != null) shown++;
    });
    f
      ..point(found)
      ..point(found);
    expect(shown, 2);
    f.drop('route');
    expect(f.problem.value, isNull);
  });

  test('a port is written with digits only', () {
    final f = SettingsForm(const SettingsSpec(port: 22));
    addTearDown(f.dispose);
    for (final text in ['0x16', '+22', '0', '65536']) {
      f.port.text = text;
      expect(f.validate(l)?.field, 'port', reason: text);
    }
    f.port.text = ' 2222 ';
    expect(f.validate(l), isNull);
    expect(f.toSpec().port, 2222);
  });

  /// The protocol was changed, and with it went the rows they are in.
  test('what has no row does not stop it, and is saved as it was', () {
    const was = SettingsSpec(
      port: 2222,
      route: RouteKind.jump,
      jumps: [JumpSpec(address: 'bastion.example.com', port: 22)],
      agent: AgentKind.socket,
      agentSocket: '/tmp/agent.sock',
      proxy: ProxyKind.http,
      proxyHost: 'proxy.example.com',
      proxyPort: 3128,
      env: [EnvVar(name: 'LANG', value: 'C')],
      serial: SerialLineSpec(
        baud: 9600,
        dataBits: 8,
        parity: ParityKind.none,
        stopBits: 1,
        flow: FlowKind.none,
      ),
    );
    List<Object?> kept(SettingsSpec s) => [
      s.port,
      s.route,
      s.jumps,
      s.proxyCommand,
      s.agent,
      s.agentSocket,
      s.proxy,
      s.proxyHost,
      s.proxyPort,
      s.env,
      s.serial?.baud,
      s.identity,
      s.identityId,
    ];
    final wrong = <String, (void Function(SettingsForm), Set<ProtocolKind>)>{
      'port': (
        (f) => f.port.text = '70000',
        {ProtocolKind.ssh, ProtocolKind.telnet},
      ),
      'route': (
        (f) => f.jumps.clear(),
        {ProtocolKind.ssh, ProtocolKind.telnet},
      ),
      'command': (
        (f) => f.route = RouteKind.command,
        {ProtocolKind.ssh, ProtocolKind.telnet},
      ),
      'proxy': (
        (f) => f.proxyHost.text = '',
        {ProtocolKind.ssh, ProtocolKind.telnet},
      ),
      'socket': ((f) => f.socket.text = ' ', {ProtocolKind.ssh}),
      'env': ((f) => f.env.text = 'LANG', {ProtocolKind.ssh}),
      'identity': (
        (f) => f
          ..setHere.add('identity')
          ..identity = IdentityChoice.use,
        {ProtocolKind.ssh},
      ),
      'serial': (
        (f) => f.serial = const SerialLineSpec(
          baud: 0,
          dataBits: 8,
          parity: ParityKind.none,
          stopBits: 1,
          flow: FlowKind.none,
        ),
        {ProtocolKind.serial},
      ),
    };
    for (final MapEntry(key: field, value: (spoil, shown)) in wrong.entries) {
      final f = SettingsForm(was);
      addTearDown(f.dispose);
      f.update(() => spoil(f));
      for (final p in ProtocolKind.values) {
        expect(
          f.validate(l, protocol: p)?.field,
          shown.contains(p) ? field : isNull,
          reason: '$field, $p',
        );
      }
      expect(f.focus, contains(field), reason: 'it takes the focus');
      expect(kept(f.toSpec()), kept(was), reason: field);
    }
  });

  test('whoever shows it is told of each change; the signature follows', () {
    final f = SettingsForm(const SettingsSpec());
    addTearDown(f.dispose);
    var told = 0;
    f.addListener(() => told++);
    final before = f.signature;

    f.take('environment', const SettingsSpec());
    f.setEnv(
      const EnvironmentView(name: 'Pruebas', short: 'qa', color: 'teal'),
    );
    f.update(() => f.keepalive = 30);
    f.drop('environment');
    expect(told, 4);
    expect(f.signature, isNot(before));
    expect(f.toSpec().keepaliveSecs, isNull, reason: 'keepalive not set here');
  });
}
