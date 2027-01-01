// What can be done to a saved host or group wherever they are listed (the
// sidebar, the Hosts page): connect, browse its files, star it, find out
// its system, edit or delete it, and the menu that offers all of that.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/providers.dart';
import '../import/import_dialog.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/app.dart';
import '../src/rust/api/vault.dart';
import '../tabs/tabs.dart';
import '../tunnels/tunnels.dart';
import '../ui/confirm.dart';
import '../ui/environment.dart';
import '../ui/undo.dart';
import 'editor/serial_fields.dart';
import 'editors.dart';
import '../ui/tokens.dart' show OwSize;

/// How a host is reached, written out: `user@address` with the port when
/// it is not 22, `telnet://address` with it when not 23, or a serial
/// port with its speed and format.
String hostAddress(HostView h) => switch (h.protocol) {
  ProtocolKind.ssh =>
    '${h.user.isEmpty ? '' : '${h.user}@'}${h.address}'
        '${h.port == 22 ? '' : ':${h.port}'}',
  ProtocolKind.telnet =>
    'telnet://${h.address}${h.port == 23 ? '' : ':${h.port}'}',
  ProtocolKind.serial =>
    '${h.address} · ${h.serial?.baud ?? 9600} ${h.serial?.frame ?? '8N1'}',
};

/// What only SSH gives: files, tunnels, keys copied over, the server's
/// system told.
bool overSsh(HostView h) => h.protocol == ProtocolKind.ssh;

/// The actions, for the widget at `context`.
class HostActions {
  HostActions(this.context, this.ref)
    : _library = ref.read(libraryProvider.notifier);

  final BuildContext context;
  final WidgetRef ref;

  /// Taken now: a change can end after the widget that asked for it is gone.
  final LibraryNotifier _library;

  void refresh() => _library.refresh();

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
      () => ref
          .read(vaelikProvider)
          .setFavorite(id: h.id, favorite: h.favorite == null),
    );
    refresh();
  }

  Future<void> editHost({String? id, String? groupId}) async {
    if (await showHostEditor(context, ref, id: id, groupId: groupId)) {
      refresh();
    }
  }

  /// A copy of `h` beside it, without the star, opened in its editor to
  /// tell it apart.
  Future<void> duplicate(HostView h) async {
    final l = context.l10n;
    final app = ref.read(vaelikProvider);
    String? copy;
    final ok = await runAction(context, () async {
      final s = app.host(id: h.id).spec;
      copy = await app.createHost(
        spec: HostSpec(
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
    refresh();
    if (ok && copy != null && context.mounted) await editHost(id: copy);
  }

  /// `h` into the group `groupId` (null: out of any), as it was dropped
  /// there; the notice takes it back to where it was.
  Future<void> moveToGroup(HostView h, String? groupId) async {
    final l = context.l10n;
    final app = ref.read(vaelikProvider);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final group = groupId == null
        ? l.hostsNoGroup
        : ref.read(libraryProvider).group(groupId)?.name ?? '';
    final ok = await runAction(context, () => _putInGroup(app, h.id, groupId));
    refresh();
    if (!ok || messenger == null) return;
    showUndoNotice(messenger, l.movedToGroup(h.label, group), () async {
      try {
        await _putInGroup(app, h.id, h.groupId);
      } finally {
        refresh();
      }
    });
  }

  /// Everything else of the host stays as it is at that moment.
  static Future<void> _putInGroup(
    Vaelik app,
    String id,
    String? groupId,
  ) async {
    final d = app.host(id: id);
    final s = d.spec;
    await app.updateHost(
      id: id,
      rev: d.rev,
      spec: HostSpec(
        label: s.label,
        address: s.address,
        groupId: groupId,
        tags: s.tags,
        notes: s.notes,
        settings: s.settings,
        favorite: s.favorite,
        systemCode: s.systemCode,
      ),
      base: s,
    );
  }

  Future<void> editGroup({String? id, String? parentId}) async {
    if (await showGroupEditor(context, ref, id: id, parentId: parentId)) {
      refresh();
    }
  }

  Future<void> import() async {
    await showImport(context, ref);
    refresh();
  }

  /// Asks first, saying what goes with it, and can be undone from the
  /// notice; a host others jump through stays.
  Future<void> delete(String id, String name, {required bool group}) async {
    final l = context.l10n;
    final app = ref.read(vaelikProvider);
    final board = ref.read(tunnelBoardProvider);
    final messenger = ScaffoldMessenger.of(context);
    final ok = await confirmDestructive(
      context,
      title: group ? l.deleteGroupTitle(name) : l.deleteHostTitle(name),
      body: group
          ? _groupLosses(l, app, id)
          : l.deleteHostBody(board.ofHost(id).length),
      action: l.delete,
      actionKey: const ValueKey('host.delete.confirm'),
    );
    if (!ok) return;
    void refreshAll() {
      refresh();
      board.refresh();
    }

    try {
      await app.delete(id: id);
    } catch (e) {
      refreshAll();
      final why = isVaultError(e, VaultErrorKind.inUse)
          ? l.hostInUse(name)
          : l.deleteFailed(errorReason(l, e));
      if (!messenger.mounted) return showLateError(why, e);
      return showErrorNotice(messenger, why, e);
    }
    refreshAll();
    showUndoNotice(
      messenger,
      group ? l.groupDeleted(name) : l.hostDeleted(name),
      () async {
        try {
          await app.undoDelete(id: id);
        } finally {
          refreshAll();
        }
      },
      // The core forgets what was deleted.
      untilLock: true,
    );
  }

  /// What deleting a group does to what is in it.
  String _groupLosses(AppLocalizations l, Vaelik app, String id) {
    final hosts = ref.read(libraryProvider).countUnder(id);
    SettingsSpec? own;
    try {
      own = app.group(id: id).spec.settings;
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
    final app = ref.read(vaelikProvider);
    final messenger = ScaffoldMessenger.of(context);
    String text;
    try {
      if (await app.readOsRelease(id: h.id)) {
        final s = app.host(id: h.id).system;
        text = systemKnown(s?.code)
            ? l.systemTold(
                h.label,
                s!.name.isEmpty ? systemName(l, s.code) : s.name,
              )
            : l.systemStillUnknown(h.label);
      } else {
        text = l.systemOnNextConnection(h.label);
      }
    } catch (e) {
      refresh();
      return showErrorNotice(messenger, saveErrorText(l, e), e);
    }
    refresh();
    messenger.showSnackBar(SnackBar(content: Text(text)));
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
