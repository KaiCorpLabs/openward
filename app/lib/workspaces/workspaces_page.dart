// The «Espacios de trabajo» page: layouts of tabs and panes saved by name,
// to open again, bring up to date with what is open, rename or delete.

import '../core/library.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/workspaces.dart';
import '../tabs/tabs.dart';
import '../ui/announce.dart';
import '../ui/confirm.dart';
import '../ui/notices.dart';
import '../ui/page.dart';
import '../ui/tokens.dart';
import '../ui/vigia.dart';
import '../ui/vigia_art.dart';
import '../ui/vigia_controls.dart';
import 'vigia_workspace.dart';
import 'workspaces.dart';

/// "Guardar como espacio de trabajo": names the open tabs and saves them.
/// Under the name of a saved one it takes its place, once agreed to.
/// Returns the name saved, or null.
Future<String?> saveWorkspaceDialog(BuildContext context, WidgetRef ref) async {
  // What the dialog shows is what is saved.
  final open = captureWorkspace(ref.read(tabsProvider), '');
  if (open.tabs.isEmpty) return null;
  final choice = await showDialog<_SaveAs>(
    context: context,
    builder: (_) => _SaveWorkspace(tabs: open.tabs),
  );
  if (choice == null || !context.mounted) return null;
  final replaces = choice.replaces;
  // The one that is replaced keeps its name, as the question wrote it.
  final spec = WorkspaceSpec(
    name: replaces?.spec.name ?? choice.name.trim(),
    tabs: open.tabs,
    active: open.active,
  );
  final workspaces = ref.read(workspacesRepositoryProvider);
  final saved = await runAction(
    context,
    () => replaces == null
        ? workspaces.create(spec)
        : workspaces.update(replaces, spec),
  );
  if (!saved) return null;
  return replaces == null || !context.mounted
      ? spec.name
      : _nameNow(ref, replaces);
}

/// The name of `w` as it is now: it may have been given another meanwhile,
/// which stays.
String _nameNow(WidgetRef ref, WorkspaceView w) =>
    ref
        .read(workspacesProvider)
        .where((now) => now.id == w.id)
        .firstOrNull
        ?.spec
        .name ??
    w.spec.name;

/// Asks before the open `tabs` take the place of what `w` keeps.
Future<bool> confirmReplaceWorkspace(
  BuildContext context,
  WorkspaceView w,
  List<WorkspaceTabSpec> tabs,
) {
  final l = context.l10n;
  return confirmDestructive(
    context,
    title: l.replaceWorkspaceTitle(w.spec.name),
    body: l.replaceWorkspaceBody(
      workspaceSummary(l, w.spec.tabs.length, w.sessions),
      tabsSummary(l, tabs),
    ),
    action: l.choiceReplace,
    actionKey: const ValueKey('workspace.replace.confirm'),
  );
}

/// The name written, and the saved one that has it already.
typedef _SaveAs = ({String name, WorkspaceView? replaces});

class _SaveWorkspace extends ConsumerStatefulWidget {
  const _SaveWorkspace({required this.tabs});

  final List<WorkspaceTabSpec> tabs;

  @override
  ConsumerState<_SaveWorkspace> createState() => _SaveWorkspaceState();
}

class _SaveWorkspaceState extends ConsumerState<_SaveWorkspace> {
  late final _name = TextEditingController(text: _suggested());

  String _suggested() {
    final l = context.l10n;
    final all = ref.read(workspacesProvider);
    for (var i = 1; ; i++) {
      final name = l.workspaceNumbered(i);
      if (workspaceNamed(all, name) == null) return name;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text;
    if (name.trim().isEmpty) return;
    final replaces = workspaceNamed(ref.read(workspacesProvider), name);
    // Cancelled, the name is still here to change.
    if (replaces != null &&
        !await confirmReplaceWorkspace(context, replaces, widget.tabs)) {
      return;
    }
    if (mounted) Navigator.pop(context, (name: name, replaces: replaces));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    return AlertDialog(
      title: Text(l.saveWorkspaceTitle),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l.saveWorkspaceIntro, style: TextStyle(color: c.textMuted)),
            const SizedBox(height: 16),
            Text(l.name, style: TextStyle(color: c.textMuted)),
            const SizedBox(height: 6),
            TextField(
              key: const ValueKey('workspace.name'),
              controller: _name,
              autofocus: true,
              // The focus stays, to come back to after the question.
              onEditingComplete: _name.clearComposing,
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: 14),
            Text(
              tabsSummary(l, widget.tabs),
              style: TextStyle(fontSize: OwText.small, color: c.textMuted),
            ),
            const SizedBox(height: 6),
            _TabChips(tabs: widget.tabs),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        FilledButton(
          key: const ValueKey('workspace.save'),
          onPressed: _save,
          child: Text(l.save),
        ),
      ],
    );
  }
}

/// A workspace's tabs, each with what it connects to.
class _TabChips extends ConsumerWidget {
  const _TabChips({required this.tabs});

  final List<WorkspaceTabSpec> tabs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final t in tabs)
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: OwSpace.s4,
              vertical: OwSpace.s2,
            ),
            decoration: BoxDecoration(
              color: c.sunken,
              border: Border.all(color: c.border),
              borderRadius: BorderRadius.circular(ow.shape.radius),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  t.sftp != null
                      ? Icons.folder_outlined
                      : tabTargets(t).length > 1
                      ? Icons.vertical_split_outlined
                      : Icons.terminal,
                  size: 13,
                  color: c.textMuted,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    t.title ??
                        tabTargets(t)
                            .map((x) => targetLabel(l, ref, x))
                            .join(' · '),
                    style: const TextStyle(fontSize: OwText.small),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class WorkspacesPage extends ConsumerStatefulWidget {
  const WorkspacesPage({super.key});

  @override
  ConsumerState<WorkspacesPage> createState() => _WorkspacesPageState();
}

class _WorkspacesPageState extends ConsumerState<WorkspacesPage> {
  String? _note;
  String? _error;

  void _say(String note) {
    setState(() {
      _note = note;
      _error = null;
    });
    announce(context, note);
  }

  Future<void> _create() async {
    final name = await createWorkspaceFromHosts(context, ref);
    if (name != null && mounted) _say(context.l10n.workspaceSaved(name));
  }

  Future<void> _save() async {
    final name = await saveWorkspaceDialog(context, ref);
    if (name != null && mounted) _say(context.l10n.workspaceSaved(name));
  }

  Future<void> _update(WorkspaceView w) async {
    final l = context.l10n;
    // What the question describes is what is saved.
    final spec = captureWorkspace(ref.read(tabsProvider), w.spec.name);
    if (spec.tabs.isEmpty) return;
    final sure = await confirmReplaceWorkspace(context, w, spec.tabs);
    if (!sure || !mounted) return;
    final workspaces = ref.read(workspacesRepositoryProvider);
    try {
      await workspaces.update(w, spec);
      if (mounted) _say(l.workspaceUpdated(_nameNow(ref, w)));
    } catch (e) {
      if (!mounted) return showLateError(saveErrorText(l, e), e);
      setState(() => _error = saveErrorText(l, e));
    }
  }

  Future<void> _rename(WorkspaceView w) async {
    final l = context.l10n;
    final taken = {
      for (final other in ref.read(workspacesProvider))
        if (other.id != w.id) workspaceNameKey(other.spec.name),
    };
    final name = await askText(
      context,
      title: l.renameWorkspace,
      action: l.save,
      initial: w.spec.name,
      fieldKey: const ValueKey('workspace.rename'),
      validate: (v) => switch (v.trim()) {
        '' => '',
        // Its own name stands, even if another has it already.
        final name when name == w.spec.name => null,
        final name when taken.contains(workspaceNameKey(name)) =>
          l.workspaceNameTaken,
        _ => null,
      },
    );
    if (name == null || name.trim() == w.spec.name) return;
    if (!mounted) return;
    final workspaces = ref.read(workspacesRepositoryProvider);
    try {
      await workspaces.rename(w, name);
    } catch (e) {
      if (!mounted) return showLateError(saveErrorText(l, e), e);
      setState(() => _error = saveErrorText(l, e));
    }
  }

  Future<void> _delete(WorkspaceView w) async {
    final l = context.l10n;
    final sure = await confirmDestructive(
      context,
      title: l.deleteWorkspaceTitle(w.spec.name),
      body: l.deleteWorkspaceBody,
      action: l.delete,
      actionKey: const ValueKey('workspace.delete.confirm'),
    );
    if (!sure || !mounted) return;
    final workspaces = ref.read(workspacesRepositoryProvider);
    await runAction(
      context,
      () => workspaces.delete(w.id),
      failed: (l, e) => l.deleteFailed(errorReason(l, e)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    final l = context.l10n;
    final all = ref.watch(workspacesProvider);
    final open = captureTabs(ref.watch(tabsProvider));
    final desktop = Vigia.of(context);
    final empty = desktop && all.isEmpty;
    final missing =
        empty && ref.watch(libraryProvider.select((lib) => lib.hosts.isEmpty));
    final newSpace = VigiaButton(
      l.vigiaNewSpace,
      key: const ValueKey('vigia.space.new'),
      tone: VigiaTone.primary,
      icon: Glyph.plus,
      onPressed: _create,
    );
    final save = VigiaButton(
      l.vigiaSaveTabs,
      key: const ValueKey('workspaces.save'),
      icon: Glyph.panelsTopLeft,
      tooltip: open.isEmpty ? l.saveTabsNeedsTabs : l.saveOpenTabs,
      onPressed: open.isEmpty ? null : _save,
    );
    return ColoredBox(
      color: c.surface,
      child: ListView(
        padding: libraryPadding(context),
        children: [
          OwPageHeader(
            title: l.workspaces,
            intro: empty
                ? null
                : desktop
                ? l.vigiaWorkspacesIntro
                : l.workspacesIntro,
            action: empty
                ? null
                : desktop
                ? Wrap(
                    spacing: OwSpace.s4,
                    runSpacing: OwSpace.s4,
                    children: [if (open.isNotEmpty) save, newSpace],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      FilledButton.icon(
                        key: const ValueKey('workspaces.save'),
                        onPressed: open.isEmpty ? null : _save,
                        icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                        label: Text(l.saveOpenTabs),
                      ),
                      if (open.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: OwSpace.s3),
                          child: Text(
                            l.saveTabsNeedsTabs,
                            style: TextStyle(
                              fontSize: OwText.small,
                              color: c.textMuted,
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
          if (_note != null || _error != null)
            Padding(
              padding: const EdgeInsets.only(top: OwSpace.s5),
              child: Text(
                _error ?? _note!,
                style: TextStyle(
                  color: _error != null ? c.danger : c.textMuted,
                ),
              ),
            ),
          const SizedBox(height: 16),
          if (all.isEmpty)
            OwEmptyState(
              icon: Icons.dashboard_outlined,
              title: l.noWorkspaces,
              body: !desktop
                  ? l.noWorkspacesBody
                  : open.isNotEmpty
                  ? l.vigiaSaveLayout
                  : missing
                  ? l.vigiaNoSpaceHosts
                  : l.vigiaSpacesEmpty,
              action: desktop
                  ? Wrap(
                      alignment: WrapAlignment.center,
                      spacing: OwSpace.s4,
                      runSpacing: OwSpace.s4,
                      children: [
                        if (open.isNotEmpty) save,
                        if (!missing) newSpace,
                        if (open.isEmpty)
                          VigiaButton(
                            l.vigiaViewHosts,
                            key: const ValueKey('vigia.spaces.hosts'),
                            tone: missing
                                ? VigiaTone.primary
                                : VigiaTone.outline,
                            icon: Glyph.server,
                            onPressed: () => ref
                                .read(tabsProvider.notifier)
                                .openPage(PageKind.hosts),
                          ),
                      ],
                    )
                  : null,
            )
          else if (desktop)
            WorkspaceCards(
              spaces: all,
              menu: (w) => _menu(w, canUpdate: open.isNotEmpty),
            )
          else
            for (final w in all) _card(context, w, canUpdate: open.isNotEmpty),
        ],
      ),
    );
  }

  Widget _card(
    BuildContext context,
    WorkspaceView w, {
    required bool canUpdate,
  }) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    return Container(
      // By id: a vault may hold two with the same name.
      key: ValueKey('workspace.${w.id}'),
      margin: const EdgeInsets.only(bottom: OwSpace.s5),
      padding: const EdgeInsets.fromLTRB(
        OwSpace.s8,
        OwSpace.s6,
        OwSpace.s5,
        OwSpace.s6,
      ),
      decoration: BoxDecoration(
        color: c.raised,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  w.spec.name,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  workspaceSummary(l, w.spec.tabs.length, w.sessions),
                  style: TextStyle(fontSize: OwText.small, color: c.textMuted),
                ),
                const SizedBox(height: 8),
                _TabChips(tabs: w.spec.tabs),
              ],
            ),
          ),
          const SizedBox(width: 12),
          FilledButton(
            key: ValueKey('workspace.open.${w.id}'),
            onPressed: () => openWorkspace(ref, w),
            child: Text(l.open),
          ),
          const SizedBox(width: 4),
          _menu(w, canUpdate: canUpdate),
        ],
      ),
    );
  }

  Widget _menu(WorkspaceView w, {required bool canUpdate}) {
    final c = context.ow.colors;
    final l = context.l10n;
    return PopupMenuButton<String>(
      key: ValueKey('workspace.menu.${w.id}'),
      tooltip: l.moreActions,
      icon: Vigia.of(context)
          ? VigiaIcon(
              Glyph.ellipsis,
              color: VigiaArt.snow,
              semanticLabel: l.vigiaWorkspacesActions,
            )
          : Icon(Icons.more_horiz, size: 18, color: c.textMuted),
      padding: Vigia.of(context)
          ? EdgeInsets.zero
          : const EdgeInsets.all(OwSpace.s4),
      onSelected: (v) => switch (v) {
        'update' => _update(w),
        'rename' => _rename(w),
        _ => _delete(w),
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'update',
          enabled: canUpdate,
          child: Text(l.updateWithOpenTabs),
        ),
        PopupMenuItem(value: 'rename', child: Text(l.rename)),
        PopupMenuItem(
          value: 'delete',
          child: Text(l.delete, style: TextStyle(color: c.danger)),
        ),
      ],
    );
  }
}
