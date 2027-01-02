import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/address.dart';
import '../core/errors.dart';
import '../core/library.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/vault.dart';
import '../tabs/tabs.dart';
import '../ui/notices.dart';
import '../ui/vigia_controls.dart';
import '../ui/vigia.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';

import 'editor/form.dart';
import 'editor/pickers.dart';
import 'editor/serial_fields.dart';
import 'editor/settings_fields.dart';
import 'editor/rows.dart';
import 'editor/frame.dart';
import 'host_actions.dart' show overSsh;

export 'editor/environment_fields.dart' show showEnvDialog;
export 'editor/form.dart' show FieldProblem, agentSocketExample;
export 'editor/frame.dart' show EditorFrame;
export 'editor/rows.dart' show EditorFieldRow, editorLabelWidth;

/// Creates (no `id`) or edits a host, in a panel on the right of the
/// window. True if something was saved. A new host may start from a
/// `draft` (an address typed in the quick connection, say). `field`, a
/// setting by its vault name, opens it in view.
Future<bool> showHostEditor(
  BuildContext context,
  WidgetRef ref, {
  String? id,
  String? groupId,
  HostSpec? draft,
  String? field,
}) async {
  final hosts = ref.read(hostsRepositoryProvider);
  if (id != null && !_opens(context, () => hosts.host(id))) return false;
  return showSidePanel(
    context,
    (_) => _HostEditor(id: id, groupId: groupId, draft: draft, field: field),
  );
}

/// False, and says so, if `read` meets a record that is set aside: what the
/// editor would show and save is not known.
bool _opens(BuildContext context, void Function() read) {
  try {
    read();
  } on VaultError catch (e) {
    if (e.kind != VaultErrorKind.damaged) return true;
    if (ScaffoldMessenger.maybeOf(context) ?? appMessenger.currentState
        case final messenger?) {
      showErrorNotice(messenger, context.l10n.editDamaged, e);
    }
    return false;
  }
  return true;
}

/// Creates (no `id`) or edits a group. True if something was saved.
Future<bool> showGroupEditor(
  BuildContext context,
  WidgetRef ref, {
  String? id,
  String? parentId,
  String? field,
}) async {
  final hosts = ref.read(hostsRepositoryProvider);
  if (id != null &&
      !_opens(context, () => hosts.inherited(hosts.group(id).spec.parentId))) {
    return false;
  }
  return showSidePanel(
    context,
    (_) => _GroupEditor(id: id, parentId: parentId, field: field),
  );
}

/// A panel on the right of the window, as editors open. True if it
/// closed saying something was saved.
Future<bool> showSidePanel(
  BuildContext context,
  WidgetBuilder builder, {
  double width = 560,
}) async {
  final ow = context.ow;
  final still = MediaQuery.of(context).disableAnimations;
  final desktop = Vigia.of(context);
  final requested = desktop
      ? math.max(width, heightForText(context, 620).clamp(620, 760).toDouble())
      : width;
  final saved = await showGeneralDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: ow.colors.scrim,
    transitionDuration: still ? Duration.zero : OwMotion.normal,
    pageBuilder: (context, _, _) => Align(
      alignment: Alignment.centerRight,
      child: SizedBox(
        // In a small window it leaves a strip of the window to click out.
        width: math.min(
          requested,
          MediaQuery.sizeOf(context).width - OwSpace.s24,
        ),
        height: double.infinity,
        child: Material(
          color: desktop ? ow.colors.surface : ow.colors.raised,
          shape: Border(left: BorderSide(color: ow.colors.outline)),
          elevation: 12,
          child: builder(context),
        ),
      ),
    ),
    transitionBuilder: (context, animation, _, child) {
      final curve = animation.drive(CurveTween(curve: Curves.easeOutCubic));
      return FadeTransition(
        opacity: curve,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0.05, 0),
            end: Offset.zero,
          ).animate(curve),
          child: child,
        ),
      );
    },
  );
  return saved ?? false;
}

/// Field errors follow the form's notifier so an edit or reset clears the
/// announcement and the decoration together. On desktop these fields are
/// already brought into view and speak their own inline message.
String? _saveMessage(
  BuildContext context,
  FieldProblem? problem,
  String? failure,
) {
  if (problem == null) return failure;
  if (Vigia.of(context) &&
      const {
        'label',
        'name',
        'address',
        'port',
        'identity',
        'env',
        'socket',
        'proxy',
        'command',
      }.contains(problem.field)) {
    return null;
  }
  return problem.text;
}

class _HostEditor extends ConsumerStatefulWidget {
  const _HostEditor({this.id, this.groupId, this.draft, this.field});

  final String? id;
  final String? groupId;
  final HostSpec? draft;
  final String? field;

  @override
  ConsumerState<_HostEditor> createState() => _HostEditorState();
}

class _HostEditorState extends ConsumerState<_HostEditor> {
  late final HostDetail? _detail = widget.id == null
      ? null
      : ref.read(hostsRepositoryProvider).host(widget.id!);
  late final HostSpec _spec =
      _detail?.spec ??
      widget.draft ??
      HostSpec(label: '', address: '', groupId: widget.groupId);
  late final _label = TextEditingController(text: _spec.label);
  late final _address = TextEditingController(text: _spec.address);
  final _labelFocus = FocusNode();
  final _addressFocus = FocusNode();
  late final List<String> _tags = [..._spec.tags];
  final _tag = TextEditingController();
  late final _notes = TextEditingController(text: _spec.notes ?? '');
  late final _settings = SettingsForm(_spec.settings);
  late String? _group = _spec.groupId;
  late bool _favorite = _spec.favorite;

  /// Chosen by hand; null leaves it to what connecting tells.
  late String? _systemCode = _spec.systemCode;
  String? _error;
  Object? _cause;

  /// Typing takes the field's problem away, and its red with it.
  void _edited(String field) {
    if (_settings.errorOn(field) != null) {
      setState(() => _settings.edited(field));
    }
  }

  @override
  void initState() {
    super.initState();
    _addressFocus.addListener(_onAddressFocus);
  }

  /// Left for another field, the address is taken apart at once. Not as it
  /// opened, nor halfway through it, when it is the window that was left, or
  /// a question or the lock went over the editor.
  void _onAddressFocus() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (!mounted ||
        _addressFocus.hasFocus ||
        (state != null && state != AppLifecycleState.resumed) ||
        // Over the editor, they take the focus out of it.
        !FocusScope.of(context, createDependency: false).hasFocus ||
        _address.text == _spec.address) {
      return;
    }
    _takeAddress(context.l10n);
  }

  /// Takes what was typed as the address apart: the user and the port of
  /// `admin@10.0.0.5:2222` go to their fields, over what these had. What is
  /// wrong with it, if it is not an address.
  FieldProblem? _takeAddress(AppLocalizations l) {
    FieldProblem wrong(String text) => (field: 'address', text: text);
    final text = _address.text.trim();
    final protocol = _protocol;
    // A port of this computer, as the system calls it.
    if (protocol == ProtocolKind.serial) {
      return text.isEmpty ? wrong(l.serialPortMissing) : null;
    }
    if (text.isEmpty) return wrong(l.missingAddress);
    // Nothing looks it up: it is only what the command gets as %h, which
    // may be any name (`project:region:instance`).
    if (_settings.routeWith(_fromGroup) == RouteKind.command) return null;
    final target = QuickTarget.parse(text);
    if (target == null) {
      return wrong(switch (QuickTarget.problemOf(text)) {
        TargetProblem.password => l.addressWithPassword,
        TargetProblem.port => l.portRange,
        _ => l.addressInvalid,
      });
    }
    if (target.isSerial || (target.scheme && target.protocol != protocol)) {
      return wrong(l.addressInvalid);
    }
    if (_address.text != target.address) _address.text = target.address;
    final QuickTarget(:user, :port) = target;
    if (user != null || port != null) {
      _settings.update(() {
        if (user != null) {
          _settings.setHere.add('user');
          _settings.user.text = user;
        }
        if (port != null) {
          _settings.setHere.add('port');
          _settings.port.text = '$port';
        }
      });
      if (port != null) _settings.edited('port');
    }
    return null;
  }

  String _snapshot() => [
    _label.text,
    _address.text,
    ..._tags,
    _tag.text,
    _notes.text,
    _group,
    _favorite,
    _systemCode,
    _settings.signature,
  ].join('\u0000');

  @override
  void dispose() {
    for (final c in [_label, _address, _tag, _notes]) {
      c.dispose();
    }
    _labelFocus.dispose();
    _addressFocus.dispose();
    _settings.dispose();
    super.dispose();
  }

  Future<void> _save({bool connect = false}) async {
    final l = context.l10n;
    final label = _label.text.trim();
    // Typed and not added: they are meant to go too.
    addTags(_tags, _tag.text);
    _tag.clear();
    if (_protocol != ProtocolKind.serial) _settings.takeJump();
    final FieldProblem? problem = label.isEmpty
        ? (field: 'label', text: l.hostNeedsName)
        : _takeAddress(l) ?? _settings.validate(l, protocol: _protocol);
    _cause = null;
    _settings.point(problem);
    if (problem != null) {
      setState(() => _error = null);
      switch (problem.field) {
        case 'label':
          _labelFocus.requestFocus();
        case 'address':
          _addressFocus.requestFocus();
      }
      return;
    }
    final spec = HostSpec(
      label: label,
      address: _address.text.trim(),
      groupId: _group,
      tags: _tags,
      notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
      settings: _settings.toSpec(),
      favorite: _favorite,
      systemCode: _systemCode,
    );
    final hosts = ref.read(hostsRepositoryProvider);
    try {
      final d = _detail;
      final String id;
      if (d == null) {
        id = await hosts.createHost(spec);
      } else {
        await hosts.updateHost(d, spec);
        id = d.id;
      }
      if (!mounted) return;
      if (connect) {
        final host = ref.read(libraryProvider).host(id);
        if (host != null) ref.read(tabsProvider.notifier).openHost(host);
      }
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return showLateError(saveErrorText(l, e), e);
      setState(() {
        _error = saveErrorText(l, e);
        _cause = e;
      });
    }
  }

  Future<void> _pickGroup() async {
    final l = context.l10n;
    final chosen = await pickGroup(
      context,
      ref.read(libraryProvider),
      chosen: _group,
      title: l.group,
      none: l.noGroup,
    );
    if (chosen != null && mounted) setState(() => _group = chosen.value);
  }

  /// What its group gave when last asked.
  SettingsSpec _fromGroup = const SettingsSpec();

  /// How the host is reached with what the form says now: its own
  /// protocol, or its group's. Behind the lock, where a new size or theme
  /// still draws it, as it was.
  ProtocolKind get _protocol {
    final hosts = ref.read(hostsRepositoryProvider);
    if (hosts.readable) _fromGroup = hosts.inherited(_group).effective;
    return _settings.protocolWith(_fromGroup);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final library = ref.watch(libraryProvider);
    final groupName = _group == null ? null : library.group(_group!)?.name;
    final mono = monoStyle(context, size: 13, color: context.ow.colors.text);
    final desktop = Vigia.of(context);
    final organization = <Widget>[
      EditorFieldRow(
        l.group,
        PickerField(
          key: const ValueKey('host.group'),
          label: l.group,
          value: groupPath(library, _group) ?? l.noGroup,
          onTap: _pickGroup,
        ),
      ),
      EditorFieldRow(l.tags, TagsField(tags: _tags, typed: _tag)),
      FavoriteRow(
        favorite: _favorite,
        onChanged: (v) => setState(() => _favorite = v),
      ),
      const SizedBox(height: 6),
    ];
    final notes = <Widget>[
      const SizedBox(height: 8),
      EditorFieldRow(
        l.notes,
        TextField(controller: _notes, minLines: 2, maxLines: 5),
      ),
    ];
    return ValueListenableBuilder<FieldProblem?>(
      valueListenable: _settings.problem,
      builder: (context, problem, _) => EditorFrame(
        icon: Glyph.server,
        title: _detail == null ? l.newHostTitle : l.editHostTitle,
        subtitle: [
          if (_spec.label.isNotEmpty) _spec.label,
          if (groupName != null) l.inGroup(groupName),
        ].join(' · ').ifEmpty,
        error: _saveMessage(context, problem, _error),
        errorCause: _cause,
        onSave: _save,
        onSaveAndConnect: () => _save(connect: true),
        connectIsMain: _detail == null,
        snapshot: _snapshot,
        children: [
          // One grid: the label on the left, as in the settings below.
          EditorSection(desktop ? l.destination : l.sectionGeneral),
          EditorFieldRow(
            l.name,
            TextField(
              key: const ValueKey('host.label'),
              controller: _label,
              focusNode: _labelFocus,
              autofocus: true,
              onChanged: (_) => _edited('label'),
              decoration: InputDecoration(
                errorText: _settings.errorOn('label'),
              ),
            ),
          ),
          // A serial host's address is its port, picked from this
          // computer's.
          ListenableBuilder(
            listenable: _settings,
            builder: (context, _) => _protocol == ProtocolKind.serial
                ? EditorFieldRow(
                    l.protocolSerial,
                    SerialPortField(
                      controller: _address,
                      focusNode: _addressFocus,
                      errorText: _settings.errorOn('address'),
                      onChanged: () => _edited('address'),
                    ),
                  )
                : EditorFieldRow(
                    l.address,
                    TextField(
                      key: const ValueKey('host.address'),
                      controller: _address,
                      focusNode: _addressFocus,
                      onChanged: (_) => _edited('address'),
                      style: mono,
                      decoration: InputDecoration(
                        hintText: l.addressHint,
                        errorText: _settings.errorOn('address'),
                        errorMaxLines: 3,
                      ),
                    ),
                  ),
          ),
          if (!desktop) ...organization,
          SettingsFields(
            form: _settings,
            organization: desktop
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      EditorSection(l.vigiaOrganization),
                      ...organization,
                      ...notes,
                    ],
                  )
                : null,
            // Jumps go by SSH.
            hosts: library.hosts.where((h) => h.id != widget.id && overSsh(h)),
            groupId: _group,
            itemId: widget.id,
            connectionTitle: l.sectionConnection,
            show: widget.field,
            // Told by the form: the mark chosen there shows here at once.
            system: ListenableBuilder(
              listenable: _settings,
              builder: (context, _) => SystemBlock(
                told: _detail?.system,
                chosen: _systemCode,
                env:
                    _settings.envMark ??
                    (_settings.setHere.contains('environment')
                        ? null
                        : _group == null
                        ? null
                        : library.group(_group!)?.environment),
                onChanged: (code) => setState(() => _systemCode = code),
              ),
            ),
          ),
          if (!desktop) ...notes,
        ],
      ),
    );
  }
}

class _GroupEditor extends ConsumerStatefulWidget {
  const _GroupEditor({this.id, this.parentId, this.field});

  final String? id;
  final String? parentId;
  final String? field;

  @override
  ConsumerState<_GroupEditor> createState() => _GroupEditorState();
}

class _GroupEditorState extends ConsumerState<_GroupEditor> {
  late final GroupDetail? _detail = widget.id == null
      ? null
      : ref.read(hostsRepositoryProvider).group(widget.id!);
  late final GroupSpec _spec =
      _detail?.spec ?? GroupSpec(name: '', parentId: widget.parentId);
  late final _name = TextEditingController(text: _spec.name);
  final _nameFocus = FocusNode();
  late final _settings = SettingsForm(_spec.settings);
  late String? _parent = _spec.parentId;
  String? _error;
  Object? _cause;

  void _edited(String field) {
    if (_settings.errorOn(field) != null) {
      setState(() => _settings.edited(field));
    }
  }

  String _snapshot() =>
      [_name.text, _parent, _settings.signature].join('\u0000');

  @override
  void dispose() {
    _name.dispose();
    _nameFocus.dispose();
    _settings.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l = context.l10n;
    final hosts = ref.read(hostsRepositoryProvider);
    final name = _name.text.trim();
    // Locked, saving is what says so.
    final from = hosts.readable
        ? hosts.inherited(_parent).effective
        : const SettingsSpec();
    final protocol = _settings.protocolWith(from);
    if (protocol != ProtocolKind.serial) _settings.takeJump();
    final FieldProblem? problem = name.isEmpty
        ? (field: 'name', text: l.groupNeedsName)
        : _settings.validate(l, protocol: protocol);
    _settings.point(problem);
    if (problem?.field == 'name') _nameFocus.requestFocus();
    _cause = null;
    if (problem != null) return setState(() => _error = null);
    final spec = GroupSpec(
      name: name,
      parentId: _parent,
      settings: _settings.toSpec(),
    );
    try {
      final d = _detail;
      await (d == null ? hosts.createGroup(spec) : hosts.updateGroup(d, spec));
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      final text = isVaultError(e, VaultErrorKind.cycle)
          ? l.groupInsideItself
          : saveErrorText(l, e);
      if (!mounted) return showLateError(text, e);
      setState(() {
        _error = text;
        _cause = e;
      });
    }
  }

  Future<void> _pickParent() async {
    final l = context.l10n;
    final chosen = await pickGroup(
      context,
      ref.read(libraryProvider),
      chosen: _parent,
      title: l.inside,
      none: l.noParent,
      excluding: widget.id,
    );
    if (chosen != null && mounted) setState(() => _parent = chosen.value);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final library = ref.watch(libraryProvider);
    return ValueListenableBuilder<FieldProblem?>(
      valueListenable: _settings.problem,
      builder: (context, problem, _) => EditorFrame(
        icon: Glyph.folder,
        title: _detail == null ? l.newGroupTitle : l.editGroupTitle,
        subtitle: _spec.name.isEmpty ? null : _spec.name,
        error: _saveMessage(context, problem, _error),
        errorCause: _cause,
        onSave: _save,
        snapshot: _snapshot,
        children: [
          EditorSection(l.sectionGeneral),
          EditorFieldRow(
            l.name,
            TextField(
              key: const ValueKey('group.name'),
              controller: _name,
              focusNode: _nameFocus,
              autofocus: true,
              onChanged: (_) => _edited('name'),
              decoration: InputDecoration(errorText: _settings.errorOn('name')),
            ),
          ),
          EditorFieldRow(
            l.inside,
            PickerField(
              key: const ValueKey('group.parent'),
              label: l.inside,
              value: groupPath(library, _parent) ?? l.noParent,
              onTap: _pickParent,
            ),
          ),
          const SizedBox(height: 6),
          SettingsFields(
            form: _settings,
            hosts: library.hosts.where(overSsh),
            groupId: _parent,
            itemId: widget.id,
            connectionTitle: l.groupSettingsSection,
            show: widget.field,
            inheritors: widget.id == null
                ? null
                : library.countUnder(widget.id!),
          ),
        ],
      ),
    );
  }
}

extension on String {
  String? get ifEmpty => isEmpty ? null : this;
}
