// The connection settings a host or group edits, as a form: pure, and
// told to whoever shows it when it changes.

import 'dart:convert' show LineSplitter;
import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../../core/address.dart';
import '../../l10n/l10n.dart';
import '../../src/rust/api/vault.dart';

/// Where an agent's socket tends to be, on this system: a password
/// manager's on macOS and Linux, OpenSSH's pipe on Windows.
String get agentSocketExample => Platform.isMacOS
    ? '~/Library/Group Containers/…/agent.sock'
    : Platform.isWindows
    ? r'\\.\pipe\openssh-ssh-agent'
    : '~/.1password/agent.sock';

/// The variables sent to the server, as they are written: `NAME=value`, one
/// per line.
String envText(List<EnvVar>? vars) =>
    [for (final v in vars ?? const <EnvVar>[]) '${v.name}=${v.value}']
        .join('\n');

/// The same, read back: the value is all that follows the first `=`, and of
/// two with one name the last is kept. Null if a line is not a variable.
List<EnvVar>? parseEnv(String text) {
  final vars = <String, String>{};
  for (final line in LineSplitter.split(text)) {
    if (line.trim().isEmpty) continue;
    final at = line.indexOf('=');
    final name = at < 0 ? '' : line.substring(0, at).trim();
    if (name.isEmpty || name.contains(RegExp(r'\s'))) return null;
    vars[name] = line.substring(at + 1);
  }
  return [
    for (final MapEntry(key: name, :value) in vars.entries)
      EnvVar(name: name, value: value),
  ];
}

/// Whether anything of `v`, whose value has a line break in it, is left in
/// `text`: the line with its name, or any of those under it. Read as text,
/// each would be another variable, or none. A line that is also another of
/// `vars` is that one's.
bool _spills(EnvVar v, List<EnvVar> vars, String text) {
  if (!v.value.contains(RegExp(r'[\r\n]'))) return false;
  final left = LineSplitter.split(text).toList();
  for (final other in vars) {
    if (identical(other, v)) continue;
    LineSplitter.split(envText([other])).forEach(left.remove);
  }
  final under = LineSplitter.split(envText([v]))
      .skip(1)
      .where((line) => line.trim().isNotEmpty);
  final name = RegExp('^\\s*${RegExp.escape(v.name)}\\s*=');
  return left.any((line) => name.hasMatch(line) || under.contains(line));
}

/// What stops an editor from saving, and the field it is on.
typedef FieldProblem = ({String field, String text});

/// What the server is told the terminal is when nobody says otherwise (the
/// core's own).
const defaultTerm = 'xterm-256color';

/// The connection settings a host or group may set. A field is either set
/// here or inherited; [setHere] says which.
class SettingsForm extends ChangeNotifier {
  SettingsForm(this.original)
    : user = TextEditingController(text: original.user ?? ''),
      port = TextEditingController(text: original.port?.toString() ?? ''),
      keys = TextEditingController(
        text: (original.identityFiles ?? const []).join('\n'),
      ),
      socket = TextEditingController(text: original.agentSocket),
      command = TextEditingController(text: original.proxyCommand),
      proxyHost = TextEditingController(text: original.proxyHost),
      proxyPort = TextEditingController(
        text: original.proxyPort == 0 ? '' : '${original.proxyPort}',
      ),
      proxyUser = TextEditingController(text: original.proxyUser),
      moshServer = TextEditingController(text: original.moshServer ?? ''),
      certificates = TextEditingController(
        text: (original.certificateFiles ?? const []).join('\n'),
      ),
      term = TextEditingController(text: original.term ?? ''),
      env = TextEditingController(text: envText(original.env)),
      agentForward = original.agentForward,
      identitiesOnly = original.identitiesOnly,
      mosh = original.mosh,
      proxy = original.proxy,
      agent = original.agent,
      route = original.route,
      policy = original.hostKeyPolicy,
      legacyHostKeys = original.legacyHostKeys,
      persistent = original.persistentSession,
      sessionLog = original.sessionLog,
      keepalive = original.keepaliveSecs,
      connectTimeout = original.connectTimeoutSecs,
      identity = original.identity,
      identityId = original.identityId,
      envKind = original.environment,
      envName = original.environmentName,
      envShort = original.environmentShort,
      envColor = original.environmentColor,
      readOsRelease = original.readOsRelease,
      protocol = original.protocol,
      serial = original.serial,
      encoding = original.encoding,
      backspace = original.backspace,
      terminalScheme = original.terminalScheme,
      startupSnippet = original.startupSnippet,
      jumps = [...original.jumps],
      setHere = {
        if (original.identity != null) 'identity',
        if (original.user != null) 'user',
        if (original.port != null) 'port',
        if (original.identityFiles != null) 'identity_files',
        if (original.agent != null) 'agent',
        if (original.route != null) 'route',
        if (original.proxy != null) 'proxy',
        if (original.hostKeyPolicy != null) 'host_key_policy',
        if (original.legacyHostKeys != null) 'legacy_host_keys',
        if (original.persistentSession != null) 'persistent_session',
        if (original.sessionLog != null) 'session_log',
        if (original.keepaliveSecs != null) 'keepalive_secs',
        if (original.connectTimeoutSecs != null) 'connect_timeout_secs',
        if (original.environment != null) 'environment',
        if (original.readOsRelease != null) 'read_os_release',
        if (original.protocol != null) 'protocol',
        if (original.serial != null) 'serial',
        if (original.mosh != null) 'mosh',
        if (original.moshServer != null) 'mosh_server',
        if (original.encoding != null) 'encoding',
        if (original.backspace != null) 'backspace',
        if (original.terminalScheme != null) 'terminal_scheme',
        if (original.startupSnippet != null) 'startup_snippet',
        if (original.certificateFiles != null) 'certificate_files',
        if (original.term != null) 'term',
        if (original.env != null) 'env',
        if (original.agentForward != null) 'agent_forward',
        if (original.identitiesOnly != null) 'identities_only',
      };

  final SettingsSpec original;
  final TextEditingController user, port, keys, socket, command;
  final TextEditingController proxyHost, proxyPort, proxyUser;

  /// Where mosh-server is on the server, when not on its PATH.
  final TextEditingController moshServer;

  /// Certificates to show with the keys, one path per line; none at all if
  /// it is empty, whatever the group has.
  final TextEditingController certificates;

  /// What the server is told this terminal is.
  final TextEditingController term;

  /// The variables sent to the server, as [envText]; none if it is empty,
  /// as with [certificates].
  final TextEditingController env;

  /// What [env] was written from: the item's own, or what it inherited.
  late List<EnvVar>? _envFrom = original.env;

  /// The server can use this device's agent, and so the user's keys.
  bool? agentForward;

  /// Only the keys above, and not the agent's others.
  bool? identitiesOnly;

  /// The shell over Mosh.
  bool? mosh;

  /// The host's character set (`utf-8`, `iso-8859-1`…).
  String? encoding;

  /// What Backspace sends.
  BackspaceKind? backspace;

  /// The terminal's scheme, by id; empty for the app's own colors.
  String? terminalScheme;

  /// The snippet typed in each new shell, by id; empty for none.
  String? startupSnippet;
  AgentKind? agent;
  RouteKind? route;
  ProxyKind? proxy;
  KeyPolicy? policy;
  bool? legacyHostKeys;
  IdentityChoice? identity;
  bool? persistent;
  bool? sessionLog;
  int? keepalive;
  int? connectTimeout;

  /// With [IdentityChoice.use].
  String identityId;

  /// The mark: none, or the one in [envName], [envShort] and [envColor].
  EnvironmentKind? envKind;
  String envName, envShort, envColor;
  bool? readOsRelease;

  /// SSH, Telnet or a serial port.
  ProtocolKind? protocol;

  /// A serial port's settings.
  SerialLineSpec? serial;

  /// The jump chain, first hop first.
  final List<JumpSpec> jumps;
  final TextEditingController jumpAddress = TextEditingController();

  /// Fields this item sets itself, by their vault name.
  final Set<String> setHere;

  /// What stops it from saving, on its field: shown there, with the
  /// focus, «Advanced» opened if it is under it.
  final problem = ValueNotifier<FieldProblem?>(null);

  /// The fields a problem can be on that take the focus.
  final focus = {
    for (final f in [
      'port',
      'socket',
      'identity',
      'route',
      'jump',
      'command',
      'proxy',
      'env',
      'serial',
    ])
      f: FocusNode(),
  };

  /// The setting whose row has the field of a problem.
  static String? rowOf(String? field) => switch (field) {
    'socket' => 'agent',
    'jump' || 'command' => 'route',
    _ => field,
  };

  /// Shows what stops it from saving, also when it is what stopped it
  /// before: its field may be out of view again.
  void point(FieldProblem? found) => problem
    ..value = null
    ..value = found;

  /// The problem's text if it is on `field`.
  String? errorOn(String field) =>
      problem.value?.field == field ? problem.value!.text : null;

  /// Typing in `field` puts its problem away.
  void edited(String field) {
    if (problem.value?.field == field) problem.value = null;
  }

  /// The setting `row` is another now: no problem is left in it.
  void settled(String row) {
    if (rowOf(problem.value?.field) == row) problem.value = null;
  }

  /// Adds the jump that was typed and not added yet. False if it is not an
  /// address, and it stays there.
  bool takeJump() {
    if (route != RouteKind.jump || jumpAddress.text.trim().isEmpty) return true;
    final jump = parseJumpAddress(jumpAddress.text);
    if (jump == null) return false;
    settled('route');
    update(() {
      jumps.add(jump);
      jumpAddress.clear();
    });
    return true;
  }

  @override
  void dispose() {
    for (final c in [
      user,
      port,
      keys,
      socket,
      command,
      jumpAddress,
      proxyHost,
      proxyPort,
      proxyUser,
      moshServer,
      certificates,
      term,
      env,
    ]) {
      c.dispose();
    }
    for (final n in focus.values) {
      n.dispose();
    }
    problem.dispose();
    super.dispose();
  }

  /// Changes fields by hand, and tells whoever shows the form (the
  /// fields, and the system's preview beside them, which shows the mark).
  void update(void Function() change) {
    change();
    notifyListeners();
  }

  /// Starts setting `field` here, from the value it inherits.
  void take(String field, SettingsSpec inherited) {
    setHere.add(field);
    switch (field) {
      case 'user':
        user.text = inherited.user ?? '';
      case 'port':
        port.text = '${inherited.port ?? 22}';
      case 'identity_files':
        keys.text = (inherited.identityFiles ?? const []).join('\n');
      case 'agent':
        agent = inherited.agent ?? AgentKind.system;
        socket.text = inherited.agentSocket;
      case 'route':
        route = inherited.route ?? RouteKind.direct;
        jumps
          ..clear()
          ..addAll(inherited.jumps);
        command.text = inherited.proxyCommand;
      case 'proxy':
        proxy = inherited.proxy ?? ProxyKind.off;
        proxyHost.text = inherited.proxyHost;
        proxyPort.text = inherited.proxyPort == 0
            ? ''
            : '${inherited.proxyPort}';
        proxyUser.text = inherited.proxyUser;
      case 'host_key_policy':
        policy = inherited.hostKeyPolicy ?? KeyPolicy.ask;
      case 'legacy_host_keys':
        legacyHostKeys = inherited.legacyHostKeys ?? false;
      case 'identity':
        identity = inherited.identity ?? IdentityChoice.none;
        identityId = inherited.identityId;
      case 'persistent_session':
        persistent = inherited.persistentSession ?? false;
      case 'session_log':
        sessionLog = inherited.sessionLog ?? false;
      case 'keepalive_secs':
        keepalive = inherited.keepaliveSecs ?? 10;
      case 'connect_timeout_secs':
        connectTimeout = inherited.connectTimeoutSecs ?? 15;
      case 'environment':
        envKind = inherited.environment ?? EnvironmentKind.none;
        envName = inherited.environmentName;
        envShort = inherited.environmentShort;
        envColor = inherited.environmentColor;
      case 'read_os_release':
        readOsRelease = inherited.readOsRelease ?? false;
      case 'protocol':
        protocol = inherited.protocol ?? ProtocolKind.ssh;
      case 'serial':
        serial = inherited.serial ?? defaultSerialLine;
      case 'mosh':
        mosh = inherited.mosh ?? false;
      case 'mosh_server':
        moshServer.text = inherited.moshServer ?? 'mosh-server';
      case 'encoding':
        encoding = inherited.encoding ?? 'utf-8';
      case 'backspace':
        backspace = inherited.backspace ?? BackspaceKind.delete;
      case 'terminal_scheme':
        terminalScheme = inherited.terminalScheme ?? '';
      case 'startup_snippet':
        startupSnippet = inherited.startupSnippet ?? '';
      case 'certificate_files':
        certificates.text = (inherited.certificateFiles ?? const []).join('\n');
      case 'term':
        term.text = inherited.term ?? defaultTerm;
      case 'env':
        _envFrom = inherited.env;
        env.text = envText(_envFrom);
      case 'agent_forward':
        agentForward = inherited.agentForward ?? false;
      case 'identities_only':
        identitiesOnly = inherited.identitiesOnly ?? false;
    }
    notifyListeners();
  }

  /// The protocol in force with what the form says now: its own, or the
  /// one it inherits.
  ProtocolKind protocolWith(SettingsSpec inherited) =>
      (setHere.contains('protocol') ? protocol : inherited.protocol) ??
      ProtocolKind.ssh;

  /// The route in force, told the same way.
  RouteKind routeWith(SettingsSpec inherited) =>
      (setHere.contains('route') ? route : inherited.route) ?? RouteKind.direct;

  /// Goes back to inheriting `field`.
  void drop(String field) {
    setHere.remove(field);
    settled(field);
    switch (field) {
      case 'user':
        user.clear();
      case 'port':
        port.clear();
      case 'identity_files':
        keys.clear();
      case 'agent':
        agent = null;
        socket.clear();
      case 'route':
        route = null;
        jumps.clear();
        jumpAddress.clear();
        command.clear();
      case 'proxy':
        proxy = null;
        proxyHost.clear();
        proxyPort.clear();
        proxyUser.clear();
      case 'host_key_policy':
        policy = null;
      case 'legacy_host_keys':
        legacyHostKeys = null;
      case 'identity':
        identity = null;
        identityId = '';
      case 'persistent_session':
        persistent = null;
      case 'session_log':
        sessionLog = null;
      case 'keepalive_secs':
        keepalive = null;
      case 'connect_timeout_secs':
        connectTimeout = null;
      case 'environment':
        envKind = null;
        envName = envShort = envColor = '';
      case 'read_os_release':
        readOsRelease = null;
      case 'protocol':
        protocol = null;
      case 'serial':
        serial = null;
      case 'mosh':
        mosh = null;
      case 'mosh_server':
        moshServer.clear();
      case 'encoding':
        encoding = null;
      case 'backspace':
        backspace = null;
      case 'terminal_scheme':
        terminalScheme = null;
      case 'startup_snippet':
        startupSnippet = null;
      case 'certificate_files':
        certificates.clear();
      case 'term':
        term.clear();
      case 'env':
        _envFrom = null;
        env.clear();
      case 'agent_forward':
        agentForward = null;
      case 'identities_only':
        identitiesOnly = null;
    }
    notifyListeners();
  }

  /// What the form says now, to tell whether it changed.
  String get signature => [
    ...(setHere.toList()..sort()),
    user.text,
    port.text,
    keys.text,
    socket.text,
    command.text,
    proxyHost.text,
    proxyPort.text,
    proxyUser.text,
    moshServer.text,
    certificates.text,
    term.text,
    env.text,
    agentForward,
    identitiesOnly,
    mosh,
    encoding,
    backspace,
    terminalScheme,
    startupSnippet,
    jumpAddress.text,
    agent,
    route,
    proxy,
    policy,
    legacyHostKeys,
    identity,
    identityId,
    persistent,
    sessionLog,
    keepalive,
    connectTimeout,
    envKind,
    envName,
    envShort,
    envColor,
    readOsRelease,
    protocol,
    serial == null
        ? null
        : '${serial!.baud}|${serial!.dataBits}|${serial!.parity}|'
              '${serial!.stopBits}|${serial!.flow}',
    for (final j in jumps) '${j.hostId}|${j.address}|${j.user}|${j.port}',
  ].join('\u0000');

  /// The mark chosen here, if one is.
  EnvironmentView? get envMark =>
      setHere.contains('environment') && envKind == EnvironmentKind.mark
      ? EnvironmentView(name: envName, short: envShort, color: envColor)
      : null;

  void setEnv(EnvironmentView? mark) {
    envKind = mark == null ? EnvironmentKind.none : EnvironmentKind.mark;
    envName = mark?.name ?? '';
    envShort = mark?.short ?? '';
    envColor = mark?.color ?? '';
    notifyListeners();
  }

  /// The identity choice as the vault would take it, or null to inherit.
  IdentityChoice? get identityChoice =>
      setHere.contains('identity') ? identity : null;

  /// A proxy server is in use (not "none", not inherited).
  bool get proxyServer =>
      setHere.contains('proxy') &&
      (proxy == ProxyKind.http || proxy == ProxyKind.socks5);

  /// What is wrong with a field, whether it shows or not. One that does not
  /// is saved as it was: see [validate] and [toSpec].
  bool get _badPort {
    final p = port.text.trim();
    return setHere.contains('port') && p.isNotEmpty && parsePort(p) == null;
  }

  bool get _badSocket =>
      agent == AgentKind.socket && socket.text.trim().isEmpty;
  bool get _badIdentity =>
      identityChoice == IdentityChoice.use && identityId.isEmpty;
  bool get _badRoute =>
      (route == RouteKind.jump && jumps.isEmpty) ||
      (route == RouteKind.command && command.text.trim().isEmpty);
  bool get _badProxy =>
      proxyServer &&
      (proxyHost.text.trim().isEmpty || parsePort(proxyPort.text) == null);
  bool get _badEnv => setHere.contains('env') && _env == null;
  bool get _badSerial => setHere.contains('serial') && (serial?.baud ?? 0) < 1;

  /// What stops it from saving, and on which field; null if nothing. Only
  /// what `protocol`, the one in force, has a row for: nobody could put
  /// right what is not on show. What was typed for a jump goes first through
  /// [takeJump]: here, it is what it could not take.
  FieldProblem? validate(
    AppLocalizations l, {
    ProtocolKind protocol = ProtocolKind.ssh,
  }) {
    final ssh = protocol == ProtocolKind.ssh;
    final network = protocol != ProtocolKind.serial;
    if (network && _badPort) return (field: 'port', text: l.portRange);
    if (ssh && _badSocket) return (field: 'socket', text: l.missingSocket);
    if (ssh && _badIdentity) {
      return (field: 'identity', text: l.pickIdentity);
    }
    if (setHere.contains('environment') &&
        envKind == EnvironmentKind.mark &&
        envName.trim().isEmpty) {
      return (field: 'environment', text: l.envNeedsName);
    }
    if (network &&
        route == RouteKind.jump &&
        jumpAddress.text.trim().isNotEmpty) {
      return (field: 'jump', text: l.jumpInvalid);
    }
    if (network && _badRoute) {
      return route == RouteKind.jump
          ? (field: 'route', text: l.missingJump)
          : (field: 'command', text: l.missingProxyCommand);
    }
    if (network && _badProxy) return (field: 'proxy', text: l.missingProxy);
    if (ssh && _badEnv) {
      final spilled = _spilled;
      return (
        field: 'env',
        text: spilled == null ? l.envVarsInvalid : l.envVarSpills(spilled.name),
      );
    }
    if (!network && _badSerial) {
      return (field: 'serial', text: l.serialBaudMissing);
    }
    return null;
  }

  /// The variables, or null if they are not written as such. Untouched,
  /// those there were: one with a line break in it does not fit in a line,
  /// and with any of them edited it can only be taken away.
  List<EnvVar>? get _env => _envFrom != null && env.text == envText(_envFrom)
      ? _envFrom
      : _spilled != null
      ? null
      : parseEnv(env.text);

  /// The first of those there were that the text, edited, would break up.
  EnvVar? get _spilled =>
      _envFrom?.where((v) => _spills(v, _envFrom!, env.text)).firstOrNull;

  /// As it is saved. What is wrong and has no row to put it right in (see
  /// [validate]) stays as it was: a port that is not one is not «inherit».
  SettingsSpec toSpec() {
    String? text(String field, TextEditingController c) =>
        setHere.contains(field) && c.text.trim().isNotEmpty
        ? c.text.trim()
        : null;
    List<String> paths(TextEditingController c) => [
      for (final line in LineSplitter.split(c.text))
        if (line.trim().isNotEmpty) line.trim(),
    ];
    final files = setHere.contains('identity_files')
        ? paths(keys)
        : const <String>[];
    final was = original;
    final (agentKind, agentSocket) = _badSocket
        ? (was.agent, was.agentSocket)
        : switch (setHere.contains('agent') ? agent : null) {
            AgentKind.socket => (AgentKind.socket, socket.text.trim()),
            final kind => (kind, ''),
          };
    final (routeKind, hops, through) = _badRoute
        ? (was.route, was.jumps, was.proxyCommand)
        : switch (setHere.contains('route') ? route : null) {
            RouteKind.jump => (RouteKind.jump, jumps, ''),
            RouteKind.command => (
              RouteKind.command,
              const <JumpSpec>[],
              command.text.trim(),
            ),
            final kind => (kind, const <JumpSpec>[], ''),
          };
    final (proxyKind, server, at, account) = _badProxy
        ? (was.proxy, was.proxyHost, was.proxyPort, was.proxyUser)
        : proxyServer
        ? (
            proxy,
            proxyHost.text.trim(),
            parsePort(proxyPort.text)!,
            proxyUser.text.trim(),
          )
        : (setHere.contains('proxy') ? proxy : null, '', 0, '');
    return SettingsSpec(
      user: text('user', user),
      port: _badPort ? was.port : parsePort(text('port', port) ?? ''),
      identityFiles: files.isEmpty ? null : files,
      certificateFiles: setHere.contains('certificate_files')
          ? paths(certificates)
          : null,
      identitiesOnly: setHere.contains('identities_only')
          ? identitiesOnly
          : null,
      agent: agentKind,
      agentSocket: agentSocket,
      route: routeKind,
      jumps: hops,
      proxyCommand: through,
      proxy: proxyKind,
      proxyHost: server,
      proxyPort: at,
      proxyUser: account,
      keepaliveSecs: setHere.contains('keepalive_secs') ? keepalive : null,
      connectTimeoutSecs: setHere.contains('connect_timeout_secs')
          ? connectTimeout
          : null,
      agentForward: setHere.contains('agent_forward') ? agentForward : null,
      persistentSession: setHere.contains('persistent_session')
          ? persistent
          : null,
      sessionLog: setHere.contains('session_log') ? sessionLog : null,
      term: text('term', term),
      env: _badEnv
          ? was.env
          : setHere.contains('env')
          ? _env
          : null,
      hostKeyPolicy: setHere.contains('host_key_policy') ? policy : null,
      legacyHostKeys: setHere.contains('legacy_host_keys')
          ? legacyHostKeys
          : null,
      identity: _badIdentity ? was.identity : identityChoice,
      identityId: _badIdentity
          ? was.identityId
          : identityChoice == IdentityChoice.use
          ? identityId
          : '',
      environment: setHere.contains('environment') ? envKind : null,
      environmentName: envMark?.name ?? '',
      environmentShort: envMark?.short ?? '',
      environmentColor: envMark?.color ?? '',
      readOsRelease: setHere.contains('read_os_release') ? readOsRelease : null,
      protocol: setHere.contains('protocol') ? protocol : null,
      serial: _badSerial
          ? was.serial
          : setHere.contains('serial')
          ? serial
          : null,
      mosh: setHere.contains('mosh') ? mosh : null,
      moshServer: text('mosh_server', moshServer),
      encoding: setHere.contains('encoding') ? encoding : null,
      backspace: setHere.contains('backspace') ? backspace : null,
      terminalScheme: setHere.contains('terminal_scheme')
          ? terminalScheme
          : null,
      startupSnippet: setHere.contains('startup_snippet')
          ? startupSnippet
          : null,
    );
  }
}
