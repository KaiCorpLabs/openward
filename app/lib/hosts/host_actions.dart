// What can be done to a saved host or group wherever they are listed (the
// sidebar, the Hosts page): connect, browse its files, star it, find out
// its system, edit or delete it, and the menu that offers all of that.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/host_address.dart';
import '../core/errors.dart';
import '../core/library.dart';
import '../import/import_dialog.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/vault.dart';
import '../tabs/tabs.dart';
import '../tunnels/tunnels.dart';
import '../core/visible_text.dart' show visibleName;
import '../ui/confirm.dart';
import '../ui/vigia.dart';
import '../ui/vigia_controls.dart';
import '../ui/vigia_dialog.dart';
import '../ui/widgets.dart' show monoStyle;
import '../ui/environment.dart';
import '../ui/notices.dart';
import '../ui/undo.dart';
import 'editors.dart';
import '../ui/tokens.dart' show OwSize, OwSpace;

export '../core/host_address.dart' show hostAddress, overSsh, destinationOf;

/// What a host's system is called: as it says itself, or by its code.
String systemText(AppLocalizations l, SystemView s) =>
    s.name.isEmpty ? systemName(l, s.code) : s.name;

/// The actions, for the widget at `context`.
class HostActions {
  HostActions(this.context, this.ref)
    : _hosts = ref.read(hostsRepositoryProvider);

  final BuildContext context;
  final WidgetRef ref;

  /// Taken now: a change can end after the widget that asked for it is gone.
  final HostsRepository _hosts;

  void connect(HostView h) => ref.read(tabsProvider.notifier).openHost(h);

  /// Its files: only over SSH.
  void sftp(HostView h) {
    if (!overSsh(h)) return;
    ref.read(tabsProvider.notifier).openSftp(hostId: h.id, label: h.label);
  }

  /// Stars it, or takes the star away; says so if that fails.
  Future<void> toggleFavorite(HostView h) async {
    await runAction(
      context,
      () => _hosts.setFavorite(h.id, favorite: h.favorite == null),
    );
  }

  Future<void> editHost({String? id, String? groupId}) async {
    await showHostEditor(context, ref, id: id, groupId: groupId);
  }

  /// A copy of `h` beside it, without the star, opened in its editor to
  /// tell it apart.
  Future<void> duplicate(HostView h) async {
    final l = context.l10n;
    String? copy;
    final ok = await runAction(context, () async {
      final s = _hosts.host(h.id).spec;
      copy = await _hosts.createHost(
        HostSpec(
          label: l.copyOfName(s.label),
          address: s.address,
          groupId: s.groupId,
          tags: s.tags,
          notes: s.notes,
          settings: s.settings,
          systemCode: s.systemCode,
        ),
      );
    });
    if (ok && copy != null && context.mounted) await editHost(id: copy);
  }

  /// `h` into the group `groupId` (null: out of any), as it was dropped
  /// there; the notice takes it back to where it was.
  Future<void> moveToGroup(HostView h, String? groupId) async {
    final l = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final group = groupId == null
        ? l.hostsNoGroup
        : ref.read(libraryProvider).group(groupId)?.name ?? '';
    Future<void> put(String? groupId) => _putInGroup(h.id, groupId);
    final ok = await runAction(context, () => put(groupId));
    if (!ok || messenger == null) return;
    showUndoNotice(
      messenger,
      l.movedToGroup(h.label, group),
      () => put(h.groupId),
    );
  }

  /// Everything else of the host stays as it is at that moment.
  Future<void> _putInGroup(String id, String? groupId) async {
    final d = _hosts.host(id);
    final s = d.spec;
    await _hosts.updateHost(
      d,
      HostSpec(
        label: s.label,
        address: s.address,
        groupId: groupId,
        tags: s.tags,
        notes: s.notes,
        settings: s.settings,
        favorite: s.favorite,
        systemCode: s.systemCode,
      ),
    );
  }

  Future<void> editGroup({String? id, String? parentId}) async {
    await showGroupEditor(context, ref, id: id, parentId: parentId);
  }

  Future<void> import() => showImport(context, ref);

  /// Asks first, saying what goes with it, and can be undone from the
  /// notice; a host others jump through stays.
  Future<void> delete(String id, String name, {required bool group}) async {
    final l = context.l10n;
    final board = ref.read(tunnelBoardProvider);
    final messenger = ScaffoldMessenger.of(context);
    final ok = await confirmDestructive(
      context,
      title: group ? l.deleteGroupTitle(name) : l.deleteHostTitle(name),
      body: group
          ? _groupLosses(l, id)
          : l.deleteHostBody(board.ofHost(id).length),
      action: l.delete,
      actionKey: const ValueKey('host.delete.confirm'),
    );
    if (!ok) return;
    try {
      await _hosts.delete(id);
    } catch (e) {
      final why = isVaultError(e, VaultErrorKind.inUse)
          ? l.hostInUse(name)
          : l.deleteFailed(errorReason(l, e));
      if (!messenger.mounted) return showLateError(why, e);
      return showErrorNotice(messenger, why, e);
    }
    showUndoNotice(
      messenger,
      group ? l.groupDeleted(name) : l.hostDeleted(name),
      () => _hosts.undoDelete(id),
      // The core forgets what was deleted.
      untilLock: true,
    );
  }

  /// What deleting a group does to what is in it.
  String _groupLosses(AppLocalizations l, String id) {
    final hosts = ref.read(libraryProvider).countUnder(id);
    SettingsSpec? own;
    try {
      own = _hosts.group(id).spec.settings;
    } catch (_) {
      // Not known: better to warn of a loss that is not.
    }
    return [
      l.deleteGroupBody,
      if (hosts > 0 && (own == null || !_isEmpty(own)))
        l.deleteGroupInherit(hosts),
      if (hosts > 0 && own?.environment == EnvironmentKind.mark)
        l.deleteGroupMark(
          shownEnv(
            l,
            EnvironmentView(
              name: own!.environmentName,
              short: own.environmentShort,
              color: own.environmentColor,
            ),
          ).name,
        ),
    ].join(' ');
  }

  /// Lists are only equal to themselves, so the jumps are looked at apart.
  static bool _isEmpty(SettingsSpec s) =>
      s.jumps.isEmpty && s == SettingsSpec(jumps: s.jumps);

  /// From now on, reads the host's `/etc/os-release` after connecting, and
  /// now if it is connected; says what came of it.
  Future<void> findOutSystem(HostView h) async {
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    if (Vigia.of(context)) {
      // This choice persists for this host. Show both the scope and the
      // exact endpoint before running anything on a server.
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => VigiaDialog(
          title: l.findOutSystem,
          icon: Glyph.monitor,
          body: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: OwSpace.s10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(visibleName(destinationOf(h)), style: monoStyle(context)),
                if (h.environment case final env?) ...[
                  const SizedBox(height: OwSpace.s3),
                  EnvironmentName(env),
                ],
                const SizedBox(height: OwSpace.s6),
                Text(l.vigiaSystemBody(visibleName(h.label))),
              ],
            ),
          ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: Text(l.cancel),
            ),
            VigiaButton(
              l.vigiaSystemEnable,
              key: const ValueKey('vigia.system.enable'),
              tone: VigiaTone.primary,
              onPressed: () => Navigator.pop(context, true),
            ),
          ],
        ),
      );
      if (yes != true || !context.mounted) return;
      final current = ref.read(libraryProvider).host(h.id);
      if (current == null ||
          current.address != h.address ||
          current.user != h.user ||
          current.port != h.port ||
          current.label != h.label ||
          current.environment != h.environment ||
          !overSsh(current)) {
        showAnswerNotice(messenger, l.vigiaHostChanged);
        return;
      }
    }
    String text;
    try {
      if (await _hosts.readOsRelease(h.id)) {
        final s = _hosts.host(h.id).system;
        text = systemKnown(s?.code)
            ? l.systemTold(h.label, systemText(l, s!))
            : l.systemStillUnknown(h.label);
      } else {
        text = l.systemOnNextConnection(h.label);
      }
    } catch (e) {
      return showErrorNotice(messenger, saveErrorText(l, e), e);
    }
    showAnswerNotice(messenger, text);
  }

  /// A menu at `at`, in global coordinates; runs what is picked.
  Future<void> menu(Offset at, List<PopupMenuEntry<VoidCallback>> items) async {
    final action = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: items,
    );
    action?.call();
  }

  PopupMenuItem<VoidCallback> item(String text, VoidCallback action) =>
      PopupMenuItem(
        value: action,
        height: OwSize.control(36),
        child: Text(text),
      );

  /// A host's menu: connect, its files, the star, finding out its system
  /// while it is not known, edit and delete.
  List<PopupMenuEntry<VoidCallback>> hostMenu(HostView h) {
    final l = context.l10n;
    return [
      item(l.connect, () => connect(h)),
      if (overSsh(h)) item(l.openSftp, () => sftp(h)),
      item(
        h.favorite == null ? l.addFavorite : l.removeFavorite,
        () => toggleFavorite(h),
      ),
      if (overSsh(h) && !systemKnown(h.system?.code))
        item(l.findOutSystem, () => findOutSystem(h)),
      item(l.editEllipsis, () => editHost(id: h.id)),
      item(l.duplicate, () => duplicate(h)),
      // It asks first: «…».
      item(l.deleteEllipsis, () => delete(h.id, h.label, group: false)),
    ];
  }

  /// A group's menu: a host or a group in it, edit and delete.
  List<PopupMenuEntry<VoidCallback>> groupMenu(GroupView g) {
    final l = context.l10n;
    return [
      item(l.newHostHere, () => editHost(groupId: g.id)),
      item(l.newSubgroup, () => editGroup(parentId: g.id)),
      item(l.editGroup, () => editGroup(id: g.id)),
      item(l.deleteGroup, () => delete(g.id, g.name, group: true)),
    ];
  }
}
