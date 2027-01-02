import '../ui/notices.dart';
import '../core/library.dart';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ui/vigia_host.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/vault.dart';
import '../src/rust/api/workspaces.dart';
import '../core/visible_text.dart';
import '../ui/environment.dart' show shownEnv;
import '../ui/tokens.dart';
import '../ui/vigia.dart';
import '../ui/vigia_art.dart';
import '../ui/vigia_controls.dart';
import '../ui/vigia_dialog.dart';
import '../ui/widgets.dart';
import 'workspaces.dart';

// A host can be edited or removed independently of the workspace. Record
// just the fields that affect this review. A favorite reorder or a system
// icon learned in the background is not a destination change.
Map<String, Object?> _destinations(WorkspaceView space, Library library) {
  final result = <String, Object?>{};
  for (final target in space.spec.tabs.expand(tabTargets)) {
    final id = target?.hostId;
    if (id == null || result.containsKey(id)) continue;
    final host = library.host(id);
    result[id] = host == null
        ? null
        : (
            host.label,
            host.address,
            host.port,
            host.user,
            host.protocol,
            host.serial,
            host.environment,
            host.startupSnippet,
          );
  }
  return result;
}

/// The same review from Start, the command palette, the library and
/// a host's inspector. Do not create any sessions before the user agrees.
Future<bool> reviewWorkspace(
  BuildContext context,
  WidgetRef ref,
  WorkspaceView space,
) async {
  if (!Vigia.of(context)) {
    openWorkspace(ref, space);
    return true;
  }
  final reviewed = _destinations(space, ref.read(libraryProvider));
  final allowed = await showDialog<bool>(
    context: context,
    builder: (_) => _Destinations(space, reviewed),
  );
  if (allowed != true || !context.mounted || !ref.context.mounted) return false;
  if (!ref.read(hostsRepositoryProvider).readable) return false;
  final current = ref
      .read(workspacesProvider)
      .where((w) => w.id == space.id)
      .firstOrNull;
  if (current == null || current.rev != space.rev) return false;
  if (!mapEquals(reviewed, _destinations(current, ref.read(libraryProvider)))) {
    return false;
  }
  openWorkspace(ref, current);
  return true;
}

class _Destinations extends ConsumerWidget {
  const _Destinations(this.space, this.reviewed);
  final Map<String, Object?> reviewed;
  final WorkspaceView space;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = context.ow.colors;
    final library = ref.watch(libraryProvider);
    final tabs = space.spec.tabs;
    final now = _destinations(space, library);
    final missing = now.containsValue(null);
    final counts = <String, int>{};
    // Count sessions, including a second pane pointing to the same host.
    // Use the translated mark's name, never the color or a label heuristic.
    for (final target in tabs.expand(tabTargets)) {
      if (target?.hostId case final id?) {
        if (library.host(id)?.environment case final env?) {
          final name = shownEnv(l, env).name;
          counts[name] = (counts[name] ?? 0) + 1;
        }
      }
    }
    final changed =
        !mapEquals(reviewed, now) ||
        !ref
            .watch(workspacesProvider)
            .any((w) => w.id == space.id && w.rev == space.rev);
    return VigiaDialog(
      title: visibleName(space.spec.name),
      icon: Glyph.panelsTopLeft,
      body: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: OwSpace.s8),
        children: [
          Text(
            l.vigiaReviewSpace,
            style: TextStyle(color: c.textMuted, height: 1.45),
          ),
          if (counts.isNotEmpty) ...[
            const SizedBox(height: OwSpace.s6),
            Wrap(
              key: const ValueKey('vigia.space.environments'),
              spacing: OwSpace.s4,
              runSpacing: OwSpace.s3,
              children: [
                for (final item in counts.entries)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: c.raised,
                      border: Border.all(color: c.outline),
                      borderRadius: BorderRadius.circular(
                        context.ow.shape.control,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: OwSpace.s5,
                        vertical: OwSpace.s3,
                      ),
                      child: Text(
                        '${visibleName(item.key)} · ${l.workspaceSessions(item.value)}',
                        style: const TextStyle(
                          fontSize: OwText.body,
                          fontWeight: OwWeight.medium,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (changed || missing)
            Padding(
              padding: const EdgeInsets.only(top: OwSpace.s6),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  changed ? l.vigiaSpaceChanged : l.vigiaSpaceMissing,
                  style: TextStyle(color: c.warn),
                ),
              ),
            ),
          for (final (i, tab) in tabs.indexed) ...[
            const SizedBox(height: OwSpace.s8),
            Text(
              [
                l.vigiaSpaceNumber(i + 1),
                if (tab.title case final title?) visibleName(title),
                if (tab.sftp != null) 'SFTP',
              ].join(' · '),
              style: TextStyle(
                color: c.textSubtle,
                fontWeight: OwWeight.medium,
                fontSize: OwText.small,
              ),
            ),
            for (final target in tabTargets(tab))
              _TargetLine(target, full: true, files: tab.sftp != null),
          ],
        ],
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: Text(l.cancel),
        ),
        VigiaButton(
          l.vigiaOpenSpace,
          key: const ValueKey('vigia.openSpace.confirm'),
          tone: VigiaTone.primary,
          after: Glyph.arrowUpRight,
          onPressed: changed ? null : () => Navigator.pop(context, true),
        ),
      ],
    );
  }
}

class _TargetLine extends ConsumerWidget {
  const _TargetLine(this.target, {this.full = false, this.files = false});
  final WorkspaceTarget? target;
  final bool full;
  final bool files;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = context.ow.colors;
    final id = target?.hostId;
    final host = id == null
        ? null
        : ref.watch(libraryProvider.select((s) => s.host(id)));
    final text = visibleName(targetLabel(l, ref, target));
    final address = host == null ? null : destinationOf(host);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: OwSpace.s5),
      child: Row(
        children: [
          if (host != null)
            HostPortrait(host, size: OwSpace.s18)
          else
            SizedBox.square(
              dimension: OwSpace.s18,
              child: Center(
                child: VigiaIcon(
                  id != null
                      ? Glyph.triangleAlert
                      : files
                      ? Glyph.folder
                      : Glyph.terminal,
                  color: id == null ? c.textMuted : c.warn,
                ),
              ),
            ),
          const SizedBox(width: OwSpace.s6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: OwSpace.s4,
                  runSpacing: OwSpace.s1,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      text,
                      maxLines: full ? null : 1,
                      overflow: full ? null : TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: OwText.lead,
                        fontWeight: OwWeight.strong,
                      ),
                    ),
                    if (files && !full)
                      Text(
                        'SFTP',
                        style: TextStyle(
                          fontSize: OwText.small,
                          color: c.textMuted,
                        ),
                      ),
                    if (host?.environment case final env?)
                      EnvironmentName(env, plain: !full),
                  ],
                ),
                if (address != null) ...[
                  const SizedBox(height: OwSpace.s1),
                  Text(
                    address,
                    maxLines: full ? null : 1,
                    overflow: full ? null : TextOverflow.ellipsis,
                    style: monoStyle(
                      context,
                      size: OwText.small,
                      color: c.textMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The illustrations are keyed by the same host IDs as on Start. The
/// destination lines, including local, split and SFTP targets, stay in
/// opening order and may include the same host more than once.
class WorkspaceCards extends ConsumerWidget {
  const WorkspaceCards({super.key, required this.spaces, required this.menu});
  final List<WorkspaceView> spaces;
  final Widget Function(WorkspaceView) menu;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final library = ref.watch(libraryProvider);
    Widget card(WorkspaceView w) {
      final lines = [
        for (final t in w.spec.tabs)
          for (final target in tabTargets(t)) (target, t.sftp != null),
      ];
      final covers = {
        for (final (target, _) in lines)
          if (target?.hostId case final id?) ?library.host(id),
      };
      final corners = BorderRadius.circular(ow.shape.radiusLarge);
      return Material(
        key: ValueKey('workspace.${w.id}'),
        clipBehavior: Clip.antiAlias,
        color: c.raised,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: c.border),
          borderRadius: corners,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 112,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (covers.isEmpty)
                    const LandscapeImage(Landscape.ice)
                  else
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final host in covers.take(3))
                          Expanded(child: HostLandscape(host)),
                      ],
                    ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          VigiaArt.night.withValues(alpha: .08),
                          VigiaArt.night.withValues(alpha: .45),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    top: OwSpace.s5,
                    right: OwSpace.s5,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: VigiaArt.night.withValues(alpha: .86),
                        borderRadius: BorderRadius.circular(ow.shape.control),
                      ),
                      child: menu(w),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(OwSpace.s9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      w.spec.name,
                      style: const TextStyle(
                        fontSize: OwText.section,
                        fontWeight: OwWeight.strong,
                      ),
                    ),
                  ),
                  const SizedBox(height: OwSpace.s2),
                  Text(
                    workspaceSummary(l, w.spec.tabs.length, w.sessions),
                    style: TextStyle(color: c.textMuted, fontSize: OwText.body),
                  ),
                  const SizedBox(height: OwSpace.s5),
                  for (final (target, files) in lines.take(3))
                    _TargetLine(target, files: files),
                  if (lines.length > 3)
                    Text(
                      l.vigiaAdditionalTargets(lines.length - 3),
                      style: TextStyle(color: c.textMuted),
                    ),
                  const SizedBox(height: OwSpace.s6),
                  VigiaButton(
                    l.vigiaOpenSpace,
                    key: ValueKey('workspace.open.${w.id}'),
                    icon: Glyph.panelsTopLeft,
                    tone: VigiaTone.soft,
                    onPressed: () => reviewWorkspace(context, ref, w),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, box) {
        const gap = OwSpace.s8;
        final cols =
            ((box.maxWidth + gap) / (heightForText(context, 310) + gap))
                .floor()
                .clamp(1, spaces.length == 2 ? 2 : 3);
        final width = (box.maxWidth - gap * (cols - 1)) / cols;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final space in spaces)
              SizedBox(width: width, child: card(space)),
          ],
        );
      },
    );
  }
}

Future<String?> createWorkspaceFromHosts(
  BuildContext context,
  WidgetRef ref,
) async {
  final spec = await showDialog<WorkspaceSpec>(
    context: context,
    builder: (_) => const _NewSpace(),
  );
  if (spec == null || !context.mounted) return null;
  final workspaces = ref.read(workspacesRepositoryProvider);
  final result = await runAction(context, () => workspaces.create(spec));
  return result ? spec.name : null;
}

class _NewSpace extends ConsumerStatefulWidget {
  const _NewSpace();
  @override
  ConsumerState<_NewSpace> createState() => _NewSpaceState();
}

class _NewSpaceState extends ConsumerState<_NewSpace> {
  final _name = TextEditingController();
  final _search = TextEditingController();
  final _selected = <String>{};

  @override
  void dispose() {
    _name.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    final title = _name.text.trim();
    final conflict =
        workspaceNamed(ref.watch(workspacesProvider), title) != null;
    final library = ref.watch(libraryProvider);
    final filter = _search.text.trim().toLowerCase();
    final ordered = _selected.where((id) => library.host(id) != null).toList();
    final canSave = title.isNotEmpty && !conflict && ordered.isNotEmpty;
    final hosts = library.hosts
        .where(
          (h) =>
              filter.isEmpty ||
              h.label.toLowerCase().contains(filter) ||
              destinationOf(h).toLowerCase().contains(filter),
        )
        .toList();
    void toggle(HostView host) => setState(() {
      if (!_selected.remove(host.id)) _selected.add(host.id);
    });
    void create() {
      Navigator.pop(
        context,
        WorkspaceSpec(
          name: title,
          active: 0,
          tabs: [
            for (final id in ordered)
              WorkspaceTabSpec(
                panes: [
                  WorkspacePane(
                    target: WorkspaceTarget(hostId: id),
                    active: true,
                  ),
                ],
              ),
          ],
        ),
      );
    }

    return VigiaDialog(
      title: l.vigiaNewSpace,
      icon: Glyph.layoutGrid,
      body: CustomScrollView(
        shrinkWrap: true,
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: OwSpace.s8),
                Text(
                  l.vigiaChooseTargets,
                  style: TextStyle(color: c.textMuted, height: 1.45),
                ),
                const SizedBox(height: OwSpace.s8),
                TextField(
                  key: const ValueKey('vigia.space.name'),
                  controller: _name,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: l.name,
                    errorText: conflict ? l.workspaceNameTaken : null,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: OwSpace.s8),
                TextField(
                  key: const ValueKey('vigia.space.search'),
                  controller: _search,
                  decoration: InputDecoration(
                    hintText: l.vigiaHostsSearch,
                    prefixIcon: const Center(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: VigiaIcon(Glyph.search),
                    ),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: OwSpace.s6),
                if (hosts.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: OwSpace.s10),
                    child: Text(
                      library.hosts.isEmpty
                          ? l.vigiaNoTargets
                          : l.vigiaNoMatches,
                    ),
                  ),
              ],
            ),
          ),
          SliverList.builder(
            itemCount: hosts.length,
            itemBuilder: (_, i) {
              final host = hosts[i];
              final selected = _selected.contains(host.id);
              return VigiaTile(
                key: ValueKey('vigia.space.host.${host.id}'),
                onTap: () => toggle(host),
                selected: selected,
                padding: const EdgeInsets.symmetric(
                  horizontal: OwSpace.s6,
                  vertical: OwSpace.s1,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _TargetLine(
                        WorkspaceTarget(hostId: host.id),
                        full: true,
                      ),
                    ),
                    const SizedBox(width: OwSpace.s4),
                    if (selected)
                      VigiaIcon(Glyph.circleCheck, color: c.accentText)
                    else
                      const VigiaIcon(Glyph.plus),
                  ],
                ),
              );
            },
          ),
          const SliverToBoxAdapter(child: SizedBox(height: OwSpace.s8)),
        ],
      ),
      actions: [
        VigiaButton(
          l.cancel,
          tone: VigiaTone.quiet,
          onPressed: () => Navigator.pop(context),
        ),
        VigiaButton(
          ordered.isEmpty
              ? l.create
              : '${l.create} · ${l.vigiaHostCount(ordered.length)}',
          key: const ValueKey('vigia.space.create'),
          icon: Glyph.plus,
          tone: VigiaTone.primary,
          onPressed: canSave ? create : null,
        ),
      ],
    );
  }
}
