// What is under «Advanced»: what is changed less often.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/platform.dart';
import '../../l10n/l10n.dart';
import '../../src/rust/api/vault.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets.dart';

import 'form.dart';
import 'inheritance.dart';
import 'rows.dart';
import 'terminal_section.dart';

class AdvancedSection extends StatelessWidget {
  const AdvancedSection({
    super.key,
    required this.inheritance,
    required this.onProxyTyped,
  });

  final SettingsInheritance inheritance;

  /// The form does not tell of what is typed, and the route shown under the
  /// proxy has it.
  final VoidCallback onProxyTyped;

  static const _keepalives = [5, 10, 15, 30, 60, 0];
  static const _connectTimeouts = [5, 10, 15, 30, 60];

  Widget _yesNo(
    BuildContext context, {
    required String field,
    required Key key,
    required bool? value,
    required ValueChanged<bool?> onChanged,
  }) {
    final l = context.l10n;
    return DropdownButtonFormField<bool>(
      style: fieldTextStyle(context),
      key: key,
      autofocus: inheritance.takesFocus(field),
      initialValue: value ?? false,
      isExpanded: true,
      items: [
        DropdownMenuItem(value: true, child: Text(l.yes)),
        DropdownMenuItem(value: false, child: Text(l.no)),
      ],
      onChanged: onChanged,
    );
  }

  /// "este equipo → proxy → first hop…" with what the form says now.
  String _proxyRoute(AppLocalizations l) {
    final f = inheritance.form;
    final route = f.setHere.contains('route')
        ? f.route
        : inheritance.effective.route;
    final jumps = f.setHere.contains('route')
        ? f.jumps
        : inheritance.effective.jumps;
    final proxy = '${f.proxyHost.text.trim()}:${f.proxyPort.text.trim()}';
    return [
      l.routeStart,
      proxy,
      if (route == RouteKind.jump)
        ...jumps.map((j) => inheritance.jumpLabel(l, j)),
      l.theHost,
    ].join(' → ');
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final ow = context.ow;
    final f = inheritance.form;
    final protocol = inheritance.protocol;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (protocol != ProtocolKind.serial)
          inheritance.row(
            l,
            field: 'proxy',
            label: l.proxy,
            editor: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<ProxyKind>(
                  style: fieldTextStyle(context),
                  key: const ValueKey('settings.proxy'),
                  autofocus: inheritance.takesFocus('proxy'),
                  initialValue: f.proxy ?? ProxyKind.off,
                  items: [
                    DropdownMenuItem(
                      value: ProxyKind.off,
                      child: Text(l.proxyNone),
                    ),
                    const DropdownMenuItem(
                      value: ProxyKind.http,
                      child: Text('HTTP (CONNECT)'),
                    ),
                    const DropdownMenuItem(
                      value: ProxyKind.socks5,
                      child: Text('SOCKS5'),
                    ),
                  ],
                  onChanged: (v) => f.update(() => f.proxy = v),
                ),
                if (f.proxyServer) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('settings.proxyHost'),
                          controller: f.proxyHost,
                          focusNode: f.focus['proxy'],
                          onChanged: (_) {
                            f.edited('proxy');
                            onProxyTyped();
                          },
                          style: monoStyle(
                            context,
                            size: 13,
                            color: ow.colors.text,
                          ),
                          decoration: InputDecoration(
                            labelText: l.proxyServer,
                            errorText: f.errorOn('proxy'),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 96,
                        child: TextField(
                          key: const ValueKey('settings.proxyPort'),
                          controller: f.proxyPort,
                          onChanged: (_) {
                            f.edited('proxy');
                            onProxyTyped();
                          },
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          style: monoStyle(
                            context,
                            size: 13,
                            color: ow.colors.text,
                          ),
                          decoration: InputDecoration(labelText: l.port),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const ValueKey('settings.proxyUser'),
                    controller: f.proxyUser,
                    style: monoStyle(context, size: 13, color: ow.colors.text),
                    decoration: InputDecoration(
                      labelText: l.proxyUser,
                      helperText: l.proxyUserHelp,
                      helperMaxLines: 2,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    l.proxyRouteTitle,
                    style: TextStyle(
                      fontSize: OwText.small,
                      color: ow.colors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _proxyRoute(l),
                    style: monoStyle(context, size: 12, color: ow.colors.text),
                  ),
                  if ((f.setHere.contains('route')
                          ? f.route
                          : inheritance.effective.route) ==
                      RouteKind.command) ...[
                    const SizedBox(height: 8),
                    Text(
                      l.proxyNotWithCommand,
                      style: TextStyle(
                        fontSize: OwText.small,
                        color: ow.colors.warn,
                      ),
                    ),
                  ],
                  if (f.proxy == ProxyKind.http) ...[
                    const SizedBox(height: 8),
                    Text(
                      l.proxyHttpNote,
                      style: TextStyle(
                        fontSize: OwText.small,
                        color: ow.colors.textMuted,
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        if (protocol == ProtocolKind.ssh) ...[
          inheritance.row(
            l,
            field: 'host_key_policy',
            label: l.hostKeys,
            editor: DropdownButtonFormField<KeyPolicy>(
              style: fieldTextStyle(context),
              key: const ValueKey('settings.policy'),
              autofocus: inheritance.takesFocus('host_key_policy'),
              initialValue: f.policy ?? KeyPolicy.ask,
              items: [
                for (final p in KeyPolicy.values)
                  DropdownMenuItem(value: p, child: Text(policyLabel(l, p))),
              ],
              onChanged: (v) => f.update(() => f.policy = v),
            ),
          ),
          inheritance.row(
            l,
            field: 'legacy_host_keys',
            label: l.legacyHostKeys,
            editor: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<bool>(
                  style: fieldTextStyle(context),
                  key: const ValueKey('settings.legacyHostKeys'),
                  autofocus: inheritance.takesFocus('legacy_host_keys'),
                  initialValue: f.legacyHostKeys ?? false,
                  isExpanded: true,
                  items: [
                    DropdownMenuItem(
                      value: true,
                      child: Text(l.legacyHostKeysOn),
                    ),
                    DropdownMenuItem(
                      value: false,
                      child: Text(l.legacyHostKeysOff),
                    ),
                  ],
                  onChanged: (v) => f.update(() => f.legacyHostKeys = v),
                ),
                const SizedBox(height: 8),
                Text(
                  l.legacyHostKeysNote,
                  style: TextStyle(
                    fontSize: OwText.small,
                    color: ow.colors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          inheritance.row(
            l,
            field: 'persistent_session',
            label: l.persistentSession,
            editor: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<bool>(
                  style: fieldTextStyle(context),
                  key: const ValueKey('settings.persistent'),
                  autofocus: inheritance.takesFocus('persistent_session'),
                  initialValue: f.persistent ?? false,
                  isExpanded: true,
                  items: [
                    DropdownMenuItem(value: true, child: Text(l.persistentOn)),
                    DropdownMenuItem(
                      value: false,
                      child: Text(l.persistentOff),
                    ),
                  ],
                  onChanged: (v) => f.update(() => f.persistent = v),
                ),
                const SizedBox(height: 8),
                Text(
                  l.persistentNote,
                  style: TextStyle(
                    fontSize: OwText.small,
                    color: ow.colors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          inheritance.row(
            l,
            field: 'certificate_files',
            label: l.certificateFiles,
            mono: true,
            editor: TextField(
              key: const ValueKey('settings.certificates'),
              controller: f.certificates,
              autofocus: inheritance.takesFocus('certificate_files'),
              minLines: 1,
              maxLines: 4,
              style: monoStyle(context, size: 13, color: ow.colors.text),
              decoration: InputDecoration(
                helperText: l.certificateFilesHelp,
                helperMaxLines: 3,
              ),
            ),
          ),
        ],
        if (protocol == ProtocolKind.ssh && Device.runsPrograms) ...[
          inheritance.row(
            l,
            field: 'mosh',
            label: 'Mosh',
            editor: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<bool>(
                  style: fieldTextStyle(context),
                  key: const ValueKey('settings.mosh'),
                  autofocus: inheritance.takesFocus('mosh'),
                  initialValue: f.mosh ?? false,
                  isExpanded: true,
                  items: [
                    DropdownMenuItem(value: true, child: Text(l.moshOn)),
                    DropdownMenuItem(value: false, child: Text(l.moshOff)),
                  ],
                  onChanged: (v) => f.update(() => f.mosh = v),
                ),
                const SizedBox(height: 8),
                Text(
                  l.moshNote,
                  style: TextStyle(
                    fontSize: OwText.small,
                    color: ow.colors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          // Where its server is: only while Mosh is on.
          if ((f.setHere.contains('mosh')
                  ? f.mosh
                  : inheritance.effective.mosh) ??
              false)
            inheritance.row(
              l,
              field: 'mosh_server',
              label: l.moshServer,
              mono: true,
              editor: TextField(
                key: const ValueKey('settings.moshServer'),
                controller: f.moshServer,
                autofocus: inheritance.takesFocus('mosh_server'),
                style: monoStyle(context, size: 13, color: ow.colors.text),
                decoration: InputDecoration(
                  hintText: 'mosh-server',
                  helperText: l.moshServerHelp,
                  helperMaxLines: 2,
                ),
              ),
            ),
        ],
        TerminalSection(inheritance: inheritance),
        if (protocol == ProtocolKind.ssh)
          inheritance.row(
            l,
            field: 'keepalive_secs',
            label: l.keepaliveLabel,
            editor: DropdownButtonFormField<int>(
              style: fieldTextStyle(context),
              key: const ValueKey('settings.keepalive'),
              autofocus: inheritance.takesFocus('keepalive_secs'),
              initialValue: f.keepalive ?? 10,
              isExpanded: true,
              items: [
                for (final k in {..._keepalives, ?f.keepalive})
                  DropdownMenuItem(value: k, child: Text(keepaliveLabel(l, k))),
              ],
              onChanged: (v) => f.update(() => f.keepalive = v),
            ),
          ),
        if (protocol != ProtocolKind.serial)
          inheritance.row(
            l,
            field: 'connect_timeout_secs',
            label: l.connectTimeoutLabel,
            editor: DropdownButtonFormField<int>(
              style: fieldTextStyle(context),
              key: const ValueKey('settings.connectTimeout'),
              autofocus: inheritance.takesFocus('connect_timeout_secs'),
              initialValue: f.connectTimeout ?? 15,
              isExpanded: true,
              items: [
                for (final t in {..._connectTimeouts, ?f.connectTimeout})
                  DropdownMenuItem(
                    value: t,
                    child: Text(l.connectTimeoutAfter(t)),
                  ),
              ],
              onChanged: (v) => f.update(() => f.connectTimeout = v),
            ),
          ),
        if (protocol == ProtocolKind.ssh && Device.systemAgent) ...[
          inheritance.row(
            l,
            field: 'agent',
            label: l.agent,
            editor: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<AgentKind>(
                  style: fieldTextStyle(context),
                  key: const ValueKey('settings.agent'),
                  autofocus: inheritance.takesFocus('agent'),
                  initialValue: f.agent ?? AgentKind.system,
                  items: [
                    DropdownMenuItem(
                      value: AgentKind.system,
                      child: Text(l.agentSystem),
                    ),
                    DropdownMenuItem(
                      value: AgentKind.off,
                      child: Text(l.agentNone),
                    ),
                    DropdownMenuItem(
                      value: AgentKind.socket,
                      child: Text(l.agentSocket),
                    ),
                  ],
                  onChanged: (v) => f.update(() => f.agent = v),
                ),
                if (f.agent == AgentKind.socket) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: f.socket,
                    focusNode: f.focus['socket'],
                    onChanged: (_) => f.edited('socket'),
                    style: monoStyle(context, size: 13, color: ow.colors.text),
                    decoration: InputDecoration(
                      hintText: agentSocketExample,
                      errorText: f.errorOn('socket'),
                    ),
                  ),
                ],
              ],
            ),
          ),
          inheritance.row(
            l,
            field: 'agent_forward',
            label: l.agentForward,
            editor: _yesNo(
              context,
              field: 'agent_forward',
              key: const ValueKey('settings.agentForward'),
              value: f.agentForward,
              onChanged: (v) => f.update(() => f.agentForward = v),
            ),
          ),
          // Also under a group's, which counts as much as the host's own.
          Padding(
            padding: const EdgeInsets.only(
              left: editorLabelWidth,
              right: editorResetWidth,
              bottom: OwSpace.s5,
            ),
            child: Text(
              l.agentForwardNote,
              key: const ValueKey('settings.agentForwardNote'),
              style: TextStyle(
                fontSize: OwText.small,
                color: inheritance.forwardsAgent
                    ? ow.colors.warn
                    : ow.colors.textMuted,
              ),
            ),
          ),
          inheritance.row(
            l,
            field: 'identities_only',
            label: l.offerOnlyTheseKeys,
            editor: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _yesNo(
                  context,
                  field: 'identities_only',
                  key: const ValueKey('settings.identitiesOnly'),
                  value: f.identitiesOnly,
                  onChanged: (v) => f.update(() => f.identitiesOnly = v),
                ),
                const SizedBox(height: 8),
                Text(
                  l.offerOnlyTheseKeysNote,
                  style: TextStyle(
                    fontSize: OwText.small,
                    color: ow.colors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          if (!inheritance.isHost) OsReleaseRow(inheritance: inheritance),
        ],
      ],
    );
  }
}

/// Reading os-release: under a host's system, and a group's «Advanced».
class OsReleaseRow extends StatelessWidget {
  const OsReleaseRow({super.key, required this.inheritance});

  final SettingsInheritance inheritance;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final f = inheritance.form;
    return inheritance.row(
      l,
      field: 'read_os_release',
      label: l.readOsRelease,
      editor: DropdownButtonFormField<bool>(
        style: fieldTextStyle(context),
        key: const ValueKey('settings.osRelease'),
        autofocus: inheritance.takesFocus('read_os_release'),
        initialValue: f.readOsRelease ?? false,
        isExpanded: true,
        items: [
          DropdownMenuItem(value: true, child: Text(l.readOsReleaseOn)),
          DropdownMenuItem(value: false, child: Text(l.readOsReleaseOff)),
        ],
        onChanged: (v) => f.update(() => f.readOsRelease = v),
      ),
    );
  }
}
