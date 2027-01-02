// What an item inherits, and how its settings say it: shared by the sections
// of the editor.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../core/address.dart';
import '../../core/library.dart';
import '../../core/schemes.dart';
import '../../core/settings.dart';
import '../../identities/identities.dart';
import '../../l10n/l10n.dart';
import '../../settings/appearance_page.dart' show themeName;
import '../../snippets/snippets.dart' show asksNothing, snippetsProvider;
import '../../src/rust/api/snippets.dart' show SnippetView;
import '../../src/rust/api/vault.dart';
import '../../ui/themes.dart';

import 'form.dart';
import 'rows.dart';
import 'serial_fields.dart';

/// What the item of [form] inherits with what the form says now: the value
/// of each setting, where it comes from, and its row.
///
/// It reads the providers and watches none: whoever shows it does.
class SettingsInheritance {
  SettingsInheritance(this.form, this._read, {required this.isHost});

  final SettingsForm form;

  /// A `ref`'s `read`, or a container's.
  final T Function<T>(ProviderListenable<T> provider) _read;

  /// A host, and not a group, which may have hosts of any protocol.
  final bool isHost;

  /// The row of each setting, to bring it into view.
  final _rows = <String, GlobalKey>{};

  /// The field just set here by a click on its inherited value: its
  /// editor takes the focus as it appears.
  String? _justTook;

  bool takesFocus(String field) => _justTook == field;

  /// What the item inherits before its own identity choice (for the
  /// identity row), and with it (for the rest).
  InheritedView _base = const InheritedView(
    effective: SettingsSpec(),
    origins: [],
  );
  late InheritedView _inherited = _base;
  SettingsSpec get effective => _inherited.effective;

  /// Asks the core, which waits for the vault: once for each build and each
  /// change of the form, not for each field that needs it.
  void resolve(String? groupId) {
    final hosts = _read(hostsRepositoryProvider);
    // Drawn behind the lock (a new size, another theme): as it was.
    if (!hosts.readable) return;
    _base = hosts.inherited(groupId);
    final choice = form.identityChoice;
    _inherited = choice == null
        ? _base
        : hosts.inherited(
            groupId,
            identity: choice,
            identityId: choice == IdentityChoice.use ? form.identityId : '',
          );
  }

  /// How the item is reached with what the form says now, and what it
  /// inherited when [resolve] last asked.
  ProtocolKind get protocol => form.protocolWith(effective);

  /// The agent goes with the shell, by what the form says now or by what it
  /// inherits.
  bool get forwardsAgent =>
      (form.setHere.contains('agent_forward')
          ? form.agentForward
          : effective.agentForward) ??
      false;

  /// A host reached by Telnet, where the snippet on connect is not typed. A
  /// group may have hosts of either kind.
  bool get telnetHost => isHost && protocol == ProtocolKind.telnet;

  /// It has a snippet on connect, here or from its groups, that is not typed.
  bool get snippetUnused =>
      telnetHost &&
      ((form.setHere.contains('startup_snippet')
                  ? form.startupSnippet
                  : effective.startupSnippet) ??
              '')
          .isNotEmpty;

  /// Over Telnet, only to see the one there is, and to take it away.
  bool get startupRow =>
      !telnetHost || snippetUnused || form.setHere.contains('startup_snippet');

  /// The snippets a shell can start with: those that ask nothing.
  List<SnippetView> get startupSnippets => [
    for (final s in _read(snippetsProvider))
      if (asksNothing(s)) s,
  ];

  /// The colors a host can have of its own, by id and name: the themes'
  /// terminals, the gallery's schemes and those imported.
  List<(String, String)> schemes(AppLocalizations l) => [
    for (final t in OwThemes.all.values) ('theme:${t.id}', themeName(l, t)),
    for (final s in [...knownSchemes, ..._read(settingsProvider).schemes])
      (s.id, s.name),
  ];

  String _snippetName(AppLocalizations l, String id) => id.isEmpty
      ? l.startupSnippetNone
      : _read(snippetsProvider)
                .where((s) => s.id == id)
                .firstOrNull
                ?.spec
                .label ??
            l.startupSnippetGone;

  String _schemeName(AppLocalizations l, String id) => id.isEmpty
      ? l.terminalSchemeApp
      : schemes(l).where((s) => s.$1 == id).firstOrNull?.$2 ?? id;

  String _identityLabel(AppLocalizations l, String id) {
    final all = _read(identitiesProvider);
    if (!all.hasValue) return all.hasError ? l.errInternal : '…';
    return identityById(all.value!, id)?.spec.label ?? l.deletedIdentity;
  }

  /// The identity in force with what the form says now.
  String? get identityInForce {
    final choice = form.identityChoice;
    if (choice != null) {
      return choice == IdentityChoice.use && form.identityId.isNotEmpty
          ? form.identityId
          : null;
    }
    final e = _base.effective;
    return e.identity == IdentityChoice.use ? e.identityId : null;
  }

  FieldOrigin? _originOf(String field) =>
      (field == 'identity' ? _base : _inherited).origins
          .where((o) => o.field == field)
          .firstOrNull;

  String _hostLabel(AppLocalizations l, String id) =>
      _read(libraryProvider).host(id)?.label ?? l.deletedHost;

  String jumpLabel(AppLocalizations l, JumpSpec j) {
    final id = j.hostId;
    if (id != null) return _hostLabel(l, id);
    return QuickTarget(
      address: j.address ?? '',
      user: j.user,
      port: j.port,
    ).label;
  }

  /// Where an inherited value comes from, in words.
  String origin(AppLocalizations l, String field) {
    final o = _originOf(field);
    return switch (o?.origin) {
      OriginKind.group => l.fromGroup(
        _read(libraryProvider).group(o!.groupId ?? '')?.name ?? '',
      ),
      OriginKind.identity => l.fromIdentity(
        _identityLabel(l, o!.identityId ?? ''),
      ),
      OriginKind.default_ => l.fromDefault,
      _ when field == 'identity' => l.noIdentityInherited,
      _ => l.fromNowhere,
    };
  }

  /// What `field` inherits, as text.
  String value(AppLocalizations l, String field) {
    final e = effective;
    return switch (field) {
      'user' => e.user ?? l.localUser,
      // Telnet's own port when only the defaults set one (as the core
      // does), also while the protocol is chosen here and not saved.
      'port' =>
        protocol == ProtocolKind.telnet &&
                _originOf('port')?.origin == OriginKind.default_
            ? '23'
            : '${e.port ?? 22}',
      'protocol' => protocolName(l, e.protocol ?? ProtocolKind.ssh),
      'mosh' => e.mosh ?? false ? l.moshOn : l.moshOff,
      'mosh_server' => e.moshServer ?? 'mosh-server',
      'encoding' => charsetLabel(e.encoding ?? 'utf-8'),
      'backspace' => backspaceLabel(l, e.backspace ?? BackspaceKind.delete),
      'terminal_scheme' => _schemeName(l, e.terminalScheme ?? ''),
      'startup_snippet' => _snippetName(l, e.startupSnippet ?? ''),
      'serial' => serialSummary(l, e.serial ?? defaultSerialLine),
      'identity_files' => e.identityFiles?.join(', ') ?? l.defaultKeys,
      'agent' => switch (e.agent) {
        AgentKind.off => l.agentNone,
        AgentKind.socket => e.agentSocket,
        _ => l.agentSystem,
      },
      'route' => switch (e.route) {
        RouteKind.jump => l.jumpVia(
          e.jumps.map((j) => jumpLabel(l, j)).join(' → '),
        ),
        RouteKind.command => 'ProxyCommand: ${e.proxyCommand}',
        _ => l.routeDirect,
      },
      'proxy' => switch (e.proxy) {
        ProxyKind.http => 'HTTP ${e.proxyHost}:${e.proxyPort}',
        ProxyKind.socks5 => 'SOCKS5 ${e.proxyHost}:${e.proxyPort}',
        _ => l.proxyNone,
      },
      'host_key_policy' => policyLabel(l, e.hostKeyPolicy ?? KeyPolicy.ask),
      'legacy_host_keys' =>
        e.legacyHostKeys ?? false ? l.legacyHostKeysOn : l.legacyHostKeysOff,
      'persistent_session' =>
        e.persistentSession ?? false ? l.persistentOn : l.persistentOff,
      'session_log' => e.sessionLog ?? false ? l.sessionLogOn : l.sessionLogOff,
      'keepalive_secs' => keepaliveLabel(l, e.keepaliveSecs ?? 10),
      'connect_timeout_secs' => l.connectTimeoutAfter(
        e.connectTimeoutSecs ?? 15,
      ),
      'identity' =>
        _base.effective.identity == IdentityChoice.use
            ? _identityLabel(l, _base.effective.identityId)
            : l.identityNone,
      'environment' =>
        e.environment == EnvironmentKind.mark
            ? '${e.environmentShort} · ${e.environmentName}'
            : l.envNone,
      'certificate_files' => switch (e.certificateFiles) {
        final files? when files.isNotEmpty => files.join(', '),
        _ => l.certificateFilesNone,
      },
      'term' => e.term ?? defaultTerm,
      'env' => switch (e.env) {
        final vars? when vars.isNotEmpty => [
          for (final v in vars) '${v.name}=${v.value}',
        ].join(', '),
        _ => l.envVarsNone,
      },
      'agent_forward' => e.agentForward ?? false ? l.yes : l.no,
      'identities_only' => e.identitiesOnly ?? false ? l.yes : l.no,
      'read_os_release' =>
        e.readOsRelease ?? false ? l.readOsReleaseOn : l.readOsReleaseOff,
      _ => '',
    };
  }

  /// The row of `field`: its `editor` when it is set here.
  Widget row(
    AppLocalizations l, {
    required String field,
    required String label,
    required Widget editor,
    bool mono = false,
    (String, VoidCallback)? noteAction,
  }) {
    final set = form.setHere.contains(field);
    final fromIdentity = _originOf(field)?.origin == OriginKind.identity;
    return SettingRow(
      key: _rows.putIfAbsent(field, GlobalKey.new),
      field: field,
      label: label,
      isSet: set,
      editor: editor,
      inherited: value(l, field),
      origin: origin(l, field),
      mono: mono,
      note: fromIdentity
          ? l.setHereIdentitySays(value(l, field))
          : l.setHereWouldInherit(value(l, field)),
      noteAction: noteAction,
      onChange: () => _take(l, field),
      onClear: () => form.drop(field),
    );
  }

  /// Sets `field` here. The form tells of it, and what shows it is drawn
  /// again with all of this done.
  void _take(AppLocalizations l, String field) {
    form.take(field, field == 'identity' ? _base.effective : effective);
    if (field == 'port') form.port.text = value(l, 'port');
    _justTook = field;
  }

  /// Where the row of `field` is, if it shows.
  BuildContext? rowContext(String? field) => _rows[field]?.currentContext;
}

String protocolName(AppLocalizations l, ProtocolKind p) => switch (p) {
  ProtocolKind.ssh => 'SSH',
  ProtocolKind.telnet => 'Telnet',
  ProtocolKind.serial => l.protocolSerial,
};

/// `Cada 10 s · perdida a los 20 s`, as the watcher reads it.
String keepaliveLabel(AppLocalizations l, int secs) => secs == 0
    ? l.keepaliveOff
    : l.keepaliveEvery(secs, secs * 2 < 15 ? 15 : secs * 2);

String policyLabel(AppLocalizations l, KeyPolicy p) => switch (p) {
  KeyPolicy.ask => l.policyAsk,
  KeyPolicy.acceptNew => l.policyAcceptNew,
  KeyPolicy.strict => l.policyStrict,
};

/// A character set's name as people know it.
String charsetLabel(String label) => switch (label.toLowerCase()) {
  'utf-8' => 'UTF-8',
  'iso-8859-1' => 'Latin-1 (ISO-8859-1)',
  'iso-8859-15' => 'Latin-9 (ISO-8859-15)',
  'windows-1252' => 'Windows-1252',
  'cp437' => 'CP437 (IBM PC)',
  'iso-8859-2' => 'Latin-2 (ISO-8859-2)',
  'windows-1250' => 'Windows-1250',
  'windows-1251' => 'Windows-1251',
  'koi8-r' => 'KOI8-R',
  'ibm866' => 'CP866',
  'shift_jis' => 'Shift-JIS',
  'euc-jp' => 'EUC-JP',
  'big5' => 'Big5',
  'gb18030' => 'GB18030',
  'euc-kr' => 'EUC-KR',
  _ => label,
};

String backspaceLabel(AppLocalizations l, BackspaceKind b) => switch (b) {
  BackspaceKind.delete => l.backspaceDelete,
  BackspaceKind.controlH => l.backspaceControlH,
};
