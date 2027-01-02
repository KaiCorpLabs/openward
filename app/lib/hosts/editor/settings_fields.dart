// The connection settings, each set here or inherited.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform.dart';
import '../../core/settings.dart';
import '../../identities/identities.dart';
import '../../identities/identity_editor.dart';
import '../../l10n/l10n.dart';
import '../../src/rust/api/vault.dart';
import '../../snippets/snippets.dart' show snippetsProvider;
import '../../ui/list_focus.dart' show revealRow;
import '../../ui/tokens.dart';

import 'advanced_section.dart';
import 'authentication_section.dart';
import 'connection_section.dart';
import 'environment_fields.dart';
import 'form.dart';
import 'inheritance.dart';
import 'rows.dart';

/// The connection settings, each set here or inherited, and where the
/// inherited ones come from.
class SettingsFields extends ConsumerStatefulWidget {
  const SettingsFields({
    super.key,
    required this.form,
    required this.hosts,
    required this.groupId,
    required this.connectionTitle,
    this.itemId,
    this.system,
    this.organization,
    this.inheritors,
    this.show,
  });

  final SettingsForm form;

  /// A field to open in view (under «Advanced», opened for it).
  final String? show;

  /// The title over the connection settings.
  final String connectionTitle;

  /// A host's «Sistema» block (its logo and what told it); reading
  /// os-release goes under it. Groups have none: it goes in «Advanced».
  final Widget? system;

  /// Desktop host editor: organization follows the connection details.
  /// Keep all inherited controls in a single form when changing order.
  final Widget? organization;

  /// How many hosts a group's settings reach, when it has any.
  final int? inheritors;

  /// Hosts that can be jumped through. Only gone over when one is asked
  /// for: there may be thousands.
  final Iterable<HostView> hosts;

  /// Where the item inherits from: its group, or a group's parent.
  final String? groupId;

  /// The host or the group these are of; null for a new one.
  final String? itemId;

  @override
  ConsumerState<SettingsFields> createState() => _SettingsFieldsState();
}

class _SettingsFieldsState extends ConsumerState<SettingsFields> {
  /// Whether the agent was forwarded when it was last looked at.
  late bool _forwarded;

  /// Whether it had a snippet that is not typed when it was last looked at.
  late bool _unused;

  /// Open too when a group has the agent forwarded: what lets a server use
  /// the user's keys is not left folded. Nor is why a snippet is not typed.
  late bool _more;

  /// Shared by the sections; it has the row of each setting.
  late final _inheritance = SettingsInheritance(
    widget.form,
    ref.read,
    isHost: widget.system != null,
  );

  @override
  void initState() {
    super.initState();
    _inheritance.resolve(widget.groupId);
    _forwarded = _rowForwardsAgent;
    _unused = _inheritance.snippetUnused;
    _more =
        _advanced.any(widget.form.setHere.contains) ||
        _advanced.contains(widget.show) ||
        _forwarded ||
        _unused;
    widget.form.problem.addListener(_onProblem);
    widget.form.addListener(_onForm);
    if (widget.show != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final row = _inheritance.rowContext(widget.show);
        if (mounted && row != null) {
          Scrollable.ensureVisible(row, alignment: 0.3);
        }
      });
    }
  }

  @override
  void didUpdateWidget(SettingsFields old) {
    super.didUpdateWidget(old);
    _unfold();
  }

  /// Moved to a group that has the agent forwarded, or reached by SSH from
  /// now on, it says so at once; and only then, or it could not be folded.
  /// The same with a snippet that is not typed any more.
  void _unfold() {
    _inheritance.resolve(widget.groupId);
    final (forwards, unused) = (_rowForwardsAgent, _inheritance.snippetUnused);
    if ((forwards && !_forwarded) || (unused && !_unused)) _more = true;
    _forwarded = forwards;
    _unused = unused;
  }

  @override
  void dispose() {
    widget.form.problem.removeListener(_onProblem);
    widget.form.removeListener(_onForm);
    super.dispose();
  }

  void _onForm() => setState(_unfold);

  /// A problem on a field: shown on it, «Advanced» opened if the field is
  /// under it, its row in view, and the focus there.
  void _onProblem() {
    final field = f.problem.value?.field;
    final row = SettingsForm.rowOf(field);
    setState(() {
      if (_advanced.contains(row)) _more = true;
    });
    if (field == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_inheritance.rowContext(row) case final shown?) revealRow(shown);
      f.focus[field]?.requestFocus();
    });
  }

  /// Fields under «Advanced», folded unless one is set here: those the
  /// protocol in force uses.
  List<String> get _advanced => switch (_inheritance.protocol) {
    ProtocolKind.ssh => [
      'proxy',
      'host_key_policy',
      'legacy_host_keys',
      'persistent_session',
      'certificate_files',
      // Programs of this device and its agent: not on a phone.
      if (Device.runsPrograms) ...['mosh', 'mosh_server'],
      ..._terminalFields,
      'term',
      'env',
      'session_log',
      'keepalive_secs',
      'connect_timeout_secs',
      if (Device.systemAgent) ...['agent', 'agent_forward', 'identities_only'],
      if (widget.system == null) 'read_os_release',
    ],
    ProtocolKind.telnet => [
      'proxy',
      ..._terminalFields,
      'term',
      'session_log',
      'connect_timeout_secs',
    ],
    ProtocolKind.serial => [..._terminalFields, 'session_log'],
  };

  /// How the terminal reads and shows the host, whatever reaches it.
  static const _terminalFields = [
    'encoding',
    'backspace',
    'terminal_scheme',
    'startup_snippet',
  ];

  /// The agent is forwarded, and there is a row for it: not over Telnet, nor
  /// on a phone.
  bool get _rowForwardsAgent =>
      _advanced.contains('agent_forward') && _inheritance.forwardsAgent;

  SettingsForm get f => widget.form;

  Future<void> _newIdentity() async {
    final id = await showIdentityEditor(context, ref);
    if (id == null || !mounted) return setState(() {});
    f.update(() {
      f.setHere.add('identity');
      f.identity = IdentityChoice.use;
      f.identityId = id;
    });
  }

  Future<void> _editIdentity(String id) async {
    await showIdentityEditor(context, ref, id: id);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    _inheritance.resolve(widget.groupId);
    final protocol = _inheritance.protocol;
    // The inheritance reads these to name what the rows have, and does not
    // watch them. Only those on show: watching is what loads them.
    if (protocol == ProtocolKind.ssh) ref.watch(identitiesProvider);
    if (_more) {
      ref.watch(settingsProvider);
      if (_inheritance.startupRow) ref.watch(snippetsProvider);
    }
    List<Widget> environment() => [
      EditorSection(l.sectionEnvironment),
      if (widget.system == null)
        Padding(
          padding: const EdgeInsets.only(
            bottom: OwSpace.s6,
            right: editorResetWidth,
          ),
          child: Text(l.envHint, style: TextStyle(color: c.textMuted)),
        ),
      _inheritance.row(
        l,
        field: 'environment',
        label: l.environment,
        editor: EnvPicker(
          itemId: widget.itemId,
          chosen: f.envKind == EnvironmentKind.mark
              ? EnvironmentView(
                  name: f.envName,
                  short: f.envShort,
                  color: f.envColor,
                )
              : null,
          onChanged: f.setEnv,
        ),
      ),
      if (widget.inheritors case final n? when n > 0)
        Padding(
          padding: const EdgeInsets.only(
            left: editorLabelWidth,
            right: editorResetWidth,
            bottom: OwSpace.s5,
          ),
          child: Text(
            l.envInheritors(n),
            style: TextStyle(fontSize: OwText.small, color: c.textMuted),
          ),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // How inheriting reads, before the first inherited value.
        const InheritLegend(),
        if (widget.organization == null) ...environment(),
        EditorSection(widget.connectionTitle),
        ConnectionSection(
          inheritance: _inheritance,
          hosts: widget.hosts,
          organization: widget.organization == null
              ? null
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ...environment(),
                    widget.organization!,
                    EditorSection(l.vigiaMoreSettings),
                  ],
                ),
          authentication: protocol == ProtocolKind.serial
              ? null
              : AuthenticationSection(
                  inheritance: _inheritance,
                  connectionFirst: widget.organization != null,
                  onNewIdentity: () => unawaited(_newIdentity()),
                  onEditIdentity: _editIdentity,
                ),
        ),
        AdvancedToggle(
          open: _more,
          setHere: _advanced.where(f.setHere.contains).length,
          list: switch (protocol) {
            ProtocolKind.ssh => null,
            ProtocolKind.telnet => l.advancedListTelnet,
            ProtocolKind.serial => l.advancedListSerial,
          },
          onTap: () => setState(() => _more = !_more),
        ),
        if (_more)
          AdvancedSection(
            inheritance: _inheritance,
            onProxyTyped: () => setState(() {}),
          ),
        if (widget.system case final system?) ...[
          EditorSection(l.sectionSystem),
          system,
          const SizedBox(height: 10),
          // It runs a command over SSH.
          if (protocol == ProtocolKind.ssh) ...[
            OsReleaseRow(inheritance: _inheritance),
            Padding(
              padding: const EdgeInsets.only(
                left: editorLabelWidth,
                right: editorResetWidth,
                bottom: OwSpace.s3,
              ),
              child: Text(
                l.readOsReleaseNote,
                style: TextStyle(fontSize: OwText.small, color: c.textSubtle),
              ),
            ),
          ],
        ],
      ],
    );
  }
}
