// The saved hosts and groups: what is on hand of them, the search, and the
// one place that asks the core for them or changes them.

import 'dart:collection';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../src/rust/api/app.dart';
import '../src/rust/api/vault.dart';
import 'match.dart';
import 'providers.dart';
import 'vault_changes.dart';

/// Saved hosts and groups, as the vault has them now. Looked up by id and
/// by group through indexes made once: with a thousand hosts, a scan per
/// row adds up.
class Library {
  Library({required this.hosts, required this.groups});

  final List<HostView> hosts;
  final List<GroupView> groups;

  late final Map<String, HostView> _hosts = {for (final h in hosts) h.id: h};
  late final Map<String, GroupView> _groups = {for (final g in groups) g.id: g};
  late final Map<String?, List<HostView>> _hostsIn = () {
    final out = <String?, List<HostView>>{};
    for (final h in hosts) {
      (out[h.groupId] ??= []).add(h);
    }
    return out;
  }();
  late final Map<String?, List<GroupView>> _groupsIn = () {
    final out = <String?, List<GroupView>>{};
    for (final g in groups) {
      (out[g.parentId] ??= []).add(g);
    }
    return out;
  }();
  final Map<String, int> _under = {};

  HostView? host(String id) => _hosts[id];

  GroupView? group(String id) => _groups[id];

  /// Hosts directly in `groupId` (null: at the top level).
  List<HostView> hostsIn(String? groupId) =>
      UnmodifiableListView(_hostsIn[groupId] ?? const <HostView>[]);

  List<GroupView> groupsIn(String? parentId) =>
      UnmodifiableListView(_groupsIn[parentId] ?? const <GroupView>[]);

  /// The favorites, in their order.
  late final List<HostView> favorites = List.unmodifiable(
    hosts.where((h) => h.favorite != null).toList()
      ..sort((a, b) => a.favorite!.compareTo(b.favorite!)),
  );

  /// Hosts in the group and everything under it.
  int countUnder(String groupId) => _under[groupId] ??=
      (_hostsIn[groupId]?.length ?? 0) +
      (_groupsIn[groupId] ?? const <GroupView>[]).fold(
        0,
        (n, g) => n + countUnder(g.id),
      );
}

class LibraryNotifier extends Notifier<Library> {
  @override
  Library build() {
    ref.listen(vaultChangesProvider, (_, _) => _read());
    return _load();
  }

  Library _load() {
    final app = ref.read(vaelikProvider);
    return Library(hosts: app.hosts(), groups: app.groups());
  }

  void _read() {
    if (vaultOpen(ref.read(vaelikProvider))) state = _load();
  }
}

final libraryProvider = NotifierProvider<LibraryNotifier, Library>(
  LibraryNotifier.new,
);

/// What is asked of the core about hosts and groups, and what changes them.
/// Not in [LibraryNotifier]: asking for that reads them all.
///
/// Take it before the first `await`: by the time it is needed the widget
/// may be gone, and its `ref` with it.
class HostsRepository {
  HostsRepository(this._ref);

  final Ref _ref;

  Vaelik get _app => _ref.read(vaelikProvider);
  VaultChanges get _changes => _ref.read(vaultChangesProvider.notifier);

  /// Whether what it reads can be read now: locked, all of it throws.
  bool get readable => vaultOpen(_app);

  /// A host as it is saved, and what is in force with what it inherits.
  HostDetail host(String id) => _app.host(id: id);

  GroupDetail group(String id) => _app.group(id: id);

  /// What a host or group in `groupId` (null: at the top level) gets before
  /// its own settings; with the `identity` that an editor chooses, if it
  /// makes a choice.
  InheritedView inherited(
    String? groupId, {
    IdentityChoice? identity,
    String identityId = '',
  }) => _app.inherited(
    groupId: groupId,
    identity: identity,
    identityId: identityId,
  );

  /// Returns its id.
  Future<String> createHost(HostSpec spec) =>
      _changes.write((app) => app.createHost(spec: spec));

  /// Saves `spec` over `old`, the host as it was read. What changed
  /// meanwhile (connecting learned its system) and what was changed here go
  /// together.
  Future<void> updateHost(HostDetail old, HostSpec spec) => _changes.write(
    (app) =>
        app.updateHost(id: old.id, rev: old.rev, spec: spec, base: old.spec),
  );

  /// Returns its id.
  Future<String> createGroup(GroupSpec spec) =>
      _changes.write((app) => app.createGroup(spec: spec));

  /// Saves `spec` over `old`, as it was read. What changed meanwhile and what
  /// was changed here go together; only the same field fails.
  Future<void> updateGroup(GroupDetail old, GroupSpec spec) => _changes.write(
    (app) =>
        app.updateGroup(id: old.id, rev: old.rev, spec: spec, base: old.spec),
  );

  Future<void> setFavorite(String id, {required bool favorite}) =>
      _changes.write((app) => app.setFavorite(id: id, favorite: favorite));

  Future<void> orderFavorites(List<String> ids) =>
      _changes.write((app) => app.orderFavorites(ids: ids));

  /// A host or a group.
  Future<void> delete(String id) => _changes.write((app) => app.delete(id: id));

  /// Only the last one deleted, and not once the vault has locked.
  Future<void> undoDelete(String id) =>
      _changes.write((app) => app.undoDelete(id: id));

  /// From now on reads the host's `/etc/os-release` on connecting, and now
  /// over its connection: false if it has none.
  Future<bool> readOsRelease(String id) =>
      _changes.write((app) => app.readOsRelease(id: id));

  /// What importing `file` (null: `~/.ssh/config`) would bring.
  Future<List<ImportPreview>> previewSshConfig(String? file) =>
      _app.previewSshConfig(file: file);

  Future<ImportReport> importSshConfig(
    String? file, {
    required List<String> only,
  }) => _changes.write((app) => app.importSshConfig(file: file, only: only));

  /// The character sets a host can be set to, UTF-8 first.
  List<String> charsets() => _app.charsets();

  /// The serial ports of this computer now, those on USB first.
  Future<List<SerialPortView>> serialPorts() => _app.serialPorts();
}

final hostsRepositoryProvider = Provider<HostsRepository>(HostsRepository.new);

class SearchNotifier extends Notifier<String> {
  @override
  String build() => '';

  void set(String query) => state = query;
}

final searchProvider = NotifierProvider<SearchNotifier, String>(
  SearchNotifier.new,
);

/// Hosts matching the search, or null when there is no search.
final searchResultsProvider = Provider<List<HostView>?>((ref) {
  final query = ref.watch(searchProvider).trim();
  final library = ref.watch(libraryProvider);
  if (query.isEmpty) return null;
  return HostMatcher(query, library).filter(library.hosts);
});
