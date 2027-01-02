// What was used lately on this device: the connections opened (when, and
// until when) and how often each palette action runs. In recent.json
// protected local storage owned by Rust, never synced.

import 'dart:io';
import 'dart:math' show max;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/connection.dart';
import '../core/local_documents.dart';
import '../core/settings.dart';
import '../history/history.dart' show historyPlace, notErasedNow;

@immutable
class RecentConnection {
  const RecentConnection({
    required this.where,
    required this.label,
    required this.at,
    this.ended,
    this.tmux = false,
  });

  /// Where it went: `host:<id>` or `address:<user@host:port>`.
  final String where;

  /// The host's name, or the address, when it connected.
  final String label;

  /// When it connected, in ms since the epoch.
  final int at;

  /// When it closed; null while open (or if the app quit first).
  final int? ended;

  /// The shell ran in a persistent tmux session.
  final bool tmux;

  /// How long it lasted, once closed.
  Duration? get length =>
      ended == null ? null : Duration(milliseconds: ended! - at);

  /// The saved host's id, if it is one.
  String? get hostId => where.startsWith('host:') ? where.substring(5) : null;

  /// The address typed by hand, if it was not a saved host.
  String? get address =>
      where.startsWith('address:') ? where.substring(8) : null;

  RecentConnection endedAt(int ms, {bool tmux = false}) => RecentConnection(
    where: where,
    label: label,
    at: at,
    ended: ms,
    tmux: tmux,
  );

  Map<String, Object> toJson() => {
    'where': where,
    'label': label,
    'at': at,
    'ended': ?ended,
    if (tmux) 'tmux': true,
  };

  static RecentConnection? fromJson(Object? json) {
    if (json is! Map) return null;
    final where = json['where'];
    final at = json['at'];
    if (where is! String || at is! int) return null;
    final label = json['label'];
    final ended = json['ended'];
    return RecentConnection(
      where: where,
      label: label is String ? label : '',
      at: at,
      ended: ended is int ? ended : null,
      tmux: json['tmux'] == true,
    );
  }
}

@immutable
class Recent {
  const Recent({this.connections = const [], this.actions = const {}});

  /// Newest first, one per place.
  final List<RecentConnection> connections;

  /// Times each palette action ran, by its id.
  final Map<String, int> actions;
}

/// `recent.json`, beside the settings.
final recentFileProvider = Provider<File>(
  (ref) => File('${ref.watch(settingsFileProvider).parent.path}/recent.json'),
);

class RecentNotifier extends Notifier<Recent> {
  /// The oldest go beyond this many.
  static const limit = 50;

  late LocalDocuments _store;
  @override
  Recent build() {
    _store = ref.watch(localDocumentsProvider);
    return _read();
  }

  Recent _read() {
    try {
      final json = _store.read(LocalDocument.recent);
      if (json is Map) {
        final list = json['connections'];
        final actions = json['actions'];
        return Recent(
          connections: list is List
              ? [for (final e in list) ?RecentConnection.fromJson(e)]
              : const [],
          actions: actions is Map
              ? {
                  for (final MapEntry(:key, :value) in actions.entries)
                    if (key is String && value is int && value > 0) key: value,
                }
              : const {},
        );
      }
    } catch (_) {
      // Nothing yet, or not something this version reads: start anew.
    }
    return const Recent();
  }

  /// `c` connected: first in the list, once per place. Local shells are
  /// not kept.
  void connected(ConnectionController c, {DateTime? now}) {
    if (c.isLocal) return;
    add(historyPlace(c), c.label, now: now);
  }

  /// A connection to `where` (as [historyPlace] says) came up.
  void add(String where, String label, {DateTime? now}) {
    if (!_store.visible || !ref.read(settingsProvider).recentConnections) {
      return;
    }
    final entry = RecentConnection(
      where: where,
      label: label,
      at: (now ?? DateTime.now()).millisecondsSinceEpoch,
    );
    state = Recent(
      connections: [
        entry,
        ...state.connections.where((e) => e.where != where),
      ].take(limit).toList(),
      actions: state.actions,
    );
    _save();
  }

  /// `c` closed: its entry gets when.
  void ended(ConnectionController c, {DateTime? now}) {
    if (c.isLocal) return;
    final p = c.persistent;
    end(historyPlace(c), now: now, tmux: p != null && p.inTmux);
  }

  /// The open connection to `where` closed.
  void end(String where, {DateTime? now, bool tmux = false}) =>
      _end({where: tmux}, now: now);

  /// The app leaves all of these at once: written once.
  void left(Iterable<ConnectionController> open) => _end({
    for (final c in open)
      if (!c.isLocal) historyPlace(c): c.persistent?.inTmux ?? false,
  });

  /// Those open to each place, and whether they go on in tmux.
  void _end(Map<String, bool> places, {DateTime? now}) {
    if (!_store.visible) return;
    bool open(RecentConnection e) =>
        e.ended == null && places.containsKey(e.where);
    if (!state.connections.any(open)) return;
    final ms = (now ?? DateTime.now()).millisecondsSinceEpoch;
    state = Recent(
      connections: [
        for (final e in state.connections)
          open(e) ? e.endedAt(ms, tmux: places[e.where]!) : e,
      ],
      actions: state.actions,
    );
    _save();
  }

  /// A palette action ran.
  void used(String action) {
    if (!_store.visible) return;
    state = Recent(
      connections: state.connections,
      actions: {...state.actions, action: (state.actions[action] ?? 0) + 1},
    );
    _save();
  }

  bool _held = false;

  /// Writes nothing until [reload]: the document on disk may open again
  /// at any moment, with more than what is here.
  void hold() => _held = true;

  /// Reads the document again and adds what this run has that it does not.
  void reload() {
    _held = false;
    final now = state;
    final read = _read();
    final been = {for (final e in now.connections) e.where};
    state = Recent(
      connections: [
        ...now.connections,
        ...read.connections.where((e) => !been.contains(e.where)),
      ].take(limit).toList(),
      actions: {
        ...read.actions,
        for (final MapEntry(:key, :value) in now.actions.entries)
          key: max(value, read.actions[key] ?? 0),
      },
    );
    _save();
  }

  /// Forgets the connections (the actions' counts stay), on disk too. It
  /// fails if they may still be there, and then they are back in the list, as
  /// with the command history.
  @awaitNotRequired
  Future<void> clear() async {
    if (_held || !_store.visible) throw notErasedNow(held: _held);
    final before = state.connections;
    state = Recent(actions: state.actions);
    try {
      _write();
      await _store.written(LocalDocument.recent);
    } catch (_) {
      // Not over a lock, which took them off the screen.
      if (ref.mounted && _store.visible) {
        final been = {for (final e in state.connections) e.where};
        state = Recent(
          connections: [
            ...state.connections,
            ...before.where((e) => !been.contains(e.where)),
          ].take(limit).toList(),
          actions: state.actions,
        );
      }
      rethrow;
    }
  }

  void _save() {
    if (_held || !_store.visible) return;
    try {
      _write();
    } catch (_) {
      // Kept for this run even if it cannot be saved.
    }
  }

  void _write() {
    if (state.connections.isEmpty && state.actions.isEmpty) {
      _store.erase(LocalDocument.recent);
      return;
    }
    _store.write(LocalDocument.recent, {
      'version': 1,
      'connections': [for (final e in state.connections) e.toJson()],
      if (state.actions.isNotEmpty) 'actions': state.actions,
    });
  }
}

final recentProvider = NotifierProvider<RecentNotifier, Recent>(
  RecentNotifier.new,
);
