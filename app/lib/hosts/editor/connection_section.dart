// How an item is reached: the protocol, the serial line and the route.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/address.dart';
import '../../core/library.dart';
import '../../core/platform.dart';
import '../../l10n/l10n.dart';
import '../../src/rust/api/vault.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets.dart';

import 'inheritance.dart';
import 'pickers.dart';
import 'rows.dart';
import 'serial_fields.dart';

class ConnectionSection extends ConsumerWidget {
  const ConnectionSection({
    super.key,
    required this.inheritance,
    required this.hosts,
    this.authentication,
    this.organization,
  });

  final SettingsInheritance inheritance;

  /// Hosts that can be jumped through.
  final Iterable<HostView> hosts;

  /// Who logs in, between the protocol and the route. None over a serial
  /// port.
  final Widget? authentication;
  final Widget? organization;

  Future<void> _addJumpHost(BuildContext context, WidgetRef ref) async {
    final id = await pickHost(
      context,
      ref.read(libraryProvider),
      hosts: hosts,
      title: context.l10n.addSavedHost,
    );
    if (id == null || !context.mounted) return;
    final f = inheritance.form;
    f
      ..settled('route')
      ..update(() => f.jumps.add(JumpSpec(hostId: id)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final ow = context.ow;
    final f = inheritance.form;
    final protocol = inheritance.protocol;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        inheritance.row(
          l,
          field: 'protocol',
          label: l.protocol,
          editor: DropdownButtonFormField<ProtocolKind>(
            style: fieldTextStyle(context),
            key: const ValueKey('settings.protocol'),
            autofocus: inheritance.takesFocus('protocol'),
            initialValue: f.protocol ?? ProtocolKind.ssh,
            isExpanded: true,
            items: [
              for (final p in ProtocolKind.values)
                // Serial ports only where there are (kept when already set).
                if (p != ProtocolKind.serial ||
                    Device.serialPorts ||
                    f.protocol == p)
                  DropdownMenuItem(value: p, child: Text(protocolName(l, p))),
            ],
            onChanged: (v) => f.update(() => f.protocol = v),
          ),
        ),
        if (protocol == ProtocolKind.telnet)
          Padding(
            padding: const EdgeInsets.only(
              left: editorLabelWidth,
              right: editorResetWidth,
              bottom: OwSpace.s5,
            ),
            child: Text(
              l.telnetUnencryptedNote,
              key: const ValueKey('settings.telnetNote'),
              style: TextStyle(fontSize: OwText.small, color: ow.colors.warn),
            ),
          ),
        if (protocol == ProtocolKind.serial)
          inheritance.row(
            l,
            field: 'serial',
            label: l.serialLine,
            editor: SerialLineFields(
              line: f.serial ?? defaultSerialLine,
              focusNode: f.focus['serial'],
              autofocus: inheritance.takesFocus('serial'),
              onChanged: (v) {
                f.edited('serial');
                f.update(() => f.serial = v);
              },
            ),
          ),
        ?authentication,
        ?organization,
        if (protocol != ProtocolKind.serial)
          inheritance.row(
            l,
            field: 'route',
            label: l.route,
            editor: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<RouteKind>(
                  style: fieldTextStyle(context),
                  key: const ValueKey('settings.route'),
                  focusNode: f.focus['route'],
                  autofocus: inheritance.takesFocus('route'),
                  decoration: InputDecoration(
                    errorText: f.errorOn('route'),
                    errorMaxLines: 3,
                  ),
                  initialValue: f.route ?? RouteKind.direct,
                  isExpanded: true,
                  items: [
                    DropdownMenuItem(
                      value: RouteKind.direct,
                      child: Text(l.routeDirect),
                    ),
                    DropdownMenuItem(
                      value: RouteKind.jump,
                      child: Text(l.routeJump),
                    ),
                    // A program of this device: not on a phone (kept
                    // when already set, from a desktop).
                    if (Device.runsPrograms || f.route == RouteKind.command)
                      const DropdownMenuItem(
                        value: RouteKind.command,
                        child: Text('ProxyCommand'),
                      ),
                  ],
                  onChanged: (v) {
                    f.settled('route');
                    f.update(() => f.route = v);
                  },
                ),
                if (f.route == RouteKind.jump) ...[
                  const SizedBox(height: 10),
                  JumpChain(
                    form: f,
                    label: (j) => inheritance.jumpLabel(l, j),
                    onPickHost: () => _addJumpHost(context, ref),
                  ),
                ],
                if (f.route == RouteKind.command) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: f.command,
                    focusNode: f.focus['command'],
                    onChanged: (_) => f.edited('command'),
                    style: monoStyle(context, size: 13, color: ow.colors.text),
                    decoration: InputDecoration(
                      hintText: 'cloudflared access ssh --hostname %h',
                      errorText: f.errorOn('command'),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}
