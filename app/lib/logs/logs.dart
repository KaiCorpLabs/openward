// Session logs as the app holds them: every session's entry, each read
// again when the core says it changed, and how a day, a session and its moment
// are told (docs/plan/registros.md).

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/address.dart';
import '../core/format.dart';
import '../core/platform.dart';
import '../core/providers.dart';
import '../l10n/app_localizations.dart';
import '../l10n/formats.dart';
import '../src/rust/api/logs.dart';
import '../src/rust/api/vault.dart' show EnvironmentView;

/// Count session metadata and captured output separately. The space used
/// is the recording files, not the number of commands in the history.
String sessionCounts(AppLocalizations l, LogsUsage usage) =>
    '${l.vigiaLogSessions(usage.entries)} · ${l.vigiaRecordings(usage.recorded)}';

class LogsNotifier extends Notifier<List<LogEntry>> {
  StreamSubscription<String?>? _changes;

  /// A burst of changes (a session ending prunes others) reads once.
  Timer? _pending;

  /// Those that changed in it; none for all of them.
  final _changed = <String?>{};

  /// The vault locked: nothing goes back in until they are all read again.
  bool _cleared = false;

  @override
  List<LogEntry> build() {
    final app = ref.read(vaelikProvider);
    _cleared = false;
    _changes = app.watchLogs().listen((id) {
      if (_cleared) return;
      _changed.add(id);
      _pending ??= Timer(const Duration(milliseconds: 50), _read);
    });
    ref.onDispose(() {
      unawaited(_changes?.cancel());
      _forget();
    });
    return app.logs();
  }

  void _forget() {
    _pending?.cancel();
    _pending = null;
    _changed.clear();
  }

  /// Reads again what changed: with thousands of them, each command of a
  /// session is one entry, not all.
  void _read() {
    final ids = _changed.nonNulls.toList();
    if (ids.length < _changed.length) return refresh();
    _forget();
    final app = ref.read(vaelikProvider);
    state = withChanges(state, {for (final id in ids) id: app.log(id: id)});
  }

  /// Reads them all again now.
  void refresh() {
    _forget();
    _cleared = false;
    state = ref.read(vaelikProvider).logs();
  }

  /// Lets go of them: the vault locked.
  void clear() {
    _forget();
    _cleared = true;
    state = const [];
  }
}

/// [all] of them, the newest first, with those that changed as they are now:
/// none for one that is gone.
List<LogEntry> withChanges(List<LogEntry> all, Map<String, LogEntry?> changed) {
  final left = {...changed};
  final out = [
    for (final e in all)
      if (left.containsKey(e.id)) ?left.remove(e.id) else e,
  ];
  // Those that just began go where the core has them.
  for (final e in left.values.nonNulls) {
    final after = out.indexWhere((o) => _newestFirst(e, o) < 0);
    out.insert(after < 0 ? out.length : after, e);
  }
  return out;
}

int _newestFirst(LogEntry a, LogEntry b) {
  final began = b.startedMs.compareTo(a.startedMs);
  return began != 0 ? began : b.id.compareTo(a.id);
}

/// Every session, the newest first.
final logsProvider = NotifierProvider<LogsNotifier, List<LogEntry>>(
  LogsNotifier.new,
);

/// This device's choices for the logs, kept by the core beside them.
class LogsConfigNotifier extends Notifier<LogsConfig> {
  @override
  LogsConfig build() => ref.read(vaelikProvider).logsConfig();

  LogsConfig _with({bool? recordLocal, int? keepDays, int? maxBytes}) =>
      LogsConfig(
        recordLocal: recordLocal ?? state.recordLocal,
        keepDays: keepDays ?? state.keepDays,
        maxBytes: maxBytes == null ? state.maxBytes : BigInt.from(maxBytes),
      );

  /// What these limits would delete as soon as they are [set].
  LogsDoomed wouldDelete({int? keepDays, int? maxBytes}) => ref
      .read(vaelikProvider)
      .logsWouldDelete(
        config: _with(keepDays: keepDays, maxBytes: maxBytes),
      );

  /// Changes what is given, at once. It is done when it is saved and the
  /// limits have deleted what is past them: maybe thousands of files.
  Future<void> set({bool? recordLocal, int? keepDays, int? maxBytes}) {
    final next = _with(
      recordLocal: recordLocal,
      keepDays: keepDays,
      maxBytes: maxBytes,
    );
    final app = ref.read(vaelikProvider)..setLogsConfig(config: next);
    state = next;
    return app.applyLogsConfig();
  }
}

final logsConfigProvider = NotifierProvider<LogsConfigNotifier, LogsConfig>(
  LogsConfigNotifier.new,
);

/// Whether the limits in [config] delete [e] as soon as it is not a saved one.
/// Among [all] of them, it is what the core does (`past_limits`, in its
/// logs/mod.rs): those older than the days kept, then the oldest until the
/// space fits, and never a saved one nor one that goes on.
bool expiresUnsaved(
  LogEntry e,
  List<LogEntry> all,
  LogsConfig config, {
  DateTime? now,
}) {
  final days = config.keepDays;
  final max = config.maxBytes.toInt();
  final cutoff =
      (now ?? DateTime.now()).millisecondsSinceEpoch -
      days * Duration.millisecondsPerDay;
  // The room of one that goes on counts once it ends.
  final over = all.where((o) => o.end != LogEnd.open).toList()
    ..sort((a, b) => _newestFirst(b, a));
  var total = over.fold(0, (sum, o) => sum + o.bytes.toInt());
  for (final o in over) {
    if (o.saved && o.id != e.id) continue;
    final old = days > 0 && (o.endedMs ?? o.startedMs).toInt() < cutoff;
    final goes = old || (max > 0 && total > max);
    if (o.id == e.id) return goes;
    if (goes) total -= o.bytes.toInt();
  }
  return false;
}

/// The newest recorded session of a place, as the recent connections
/// name it (`host:<id>`, `address:<label>`, `local`).
LogEntry? latestLog(List<LogEntry> entries, String where) {
  bool at(LogEntry e) => switch (e.place) {
    LogPlace.host => where == 'host:${e.hostId}',
    LogPlace.address =>
      // Its label has no brackets around an IPv6 address; a recent
      // connection does.
      where == 'address:${hostAndPort(e.label, 22)}' ||
          where == 'address:${e.address}' ||
          // An older IPv6 address, without them either. Only then is it
          // read: this goes through every log.
          (e.label.contains(':') && where == 'address:${logTarget(e)?.label}'),
    LogPlace.local => where == 'local',
  };
  return entries.where((e) => e.recorded && at(e)).firstOrNull;
}

/// Where to connect to go again where a log says; null if it does not tell.
///
/// Older logs have IPv6 addresses without brackets, with the port behind:
/// `ops@2001:db8::1:2222` reads as another address. Only what was typed by
/// hand tells them apart, as its label is the address alone.
QuickTarget? logTarget(LogEntry e) {
  final text = e.address;
  final scheme = text.indexOf('://');
  // A serial port's own colons are none of this.
  if (text.toLowerCase().startsWith('serial://')) {
    return QuickTarget.parseStored(text);
  }
  final user = text.lastIndexOf('@');
  final at = user >= 0
      ? user + 1
      : scheme >= 0
      ? scheme + 3
      : 0;
  final place = text.substring(at);
  if (place.startsWith('[') || ':'.allMatches(place).length < 2) {
    return QuickTarget.parseStored(text);
  }
  if (e.place != LogPlace.address || !place.startsWith(e.label)) return null;
  final port = place.substring(e.label.length);
  return QuickTarget.parseStored('${text.substring(0, at)}[${e.label}]$port');
}

/// The id of [latestLog]: who offers to open it need not hear of each command
/// that runs in it.
final latestLogProvider = Provider.autoDispose.family<String?, String>(
  (ref, where) => latestLog(ref.watch(logsProvider), where)?.id,
);

DateTime started(LogEntry e) =>
    DateTime.fromMillisecondsSinceEpoch(e.startedMs.toInt());

DateTime? ended(LogEntry e) => switch (e.endedMs) {
  final ms? => DateTime.fromMillisecondsSinceEpoch(ms.toInt()),
  null => null,
};

/// How long it lasted, or has lasted so far.
Duration logLength(LogEntry e, {DateTime? now}) =>
    (ended(e) ?? now ?? DateTime.now()).difference(started(e));

/// The host's mark when it began, as the vault's environment.
EnvironmentView? logEnv(LogEntry e) => switch (e.marking) {
  final m? => EnvironmentView(name: m.name, short: m.short, color: m.color),
  null => null,
};

/// The session's name: the host or address, or «Local».
String logLabel(AppLocalizations l, LogEntry e) =>
    e.place == LogPlace.local && e.label.isEmpty ? l.localShell : e.label;

/// The system of where it was: the host's, or this computer's.
String? logSystem(LogEntry e) =>
    e.place == LogPlace.local ? Device.system : e.system;

/// What kept a recording from holding all of its session.
String logStopTitle(AppLocalizations l, LogStop stop) => switch (stop) {
  LogStop.notStarted || LogStop.encrypting => l.logStopNotStarted,
  LogStop.failed => l.logStopFailed,
  LogStop.full => l.logStopFull,
};

/// And what is missing, said of one that goes on and of one that is over.
String logStopText(AppLocalizations l, LogStop stop) => switch (stop) {
  LogStop.notStarted => l.logStopNotStartedText,
  LogStop.failed => l.logStopFailedText,
  LogStop.full => l.logStopFullText,
  LogStop.encrypting => l.logStopEncryptingText,
};

DateTime _day(DateTime t) => DateTime(t.year, t.month, t.day);

/// Not 24 hours less: the day that the clocks change has 23 or 25.
DateTime _dayBefore(DateTime t) => DateTime(t.year, t.month, t.day - 1);

/// Sessions by the day they began, the newest day first; each day keeps
/// the order it was given (newest first).
List<(DateTime, List<LogEntry>)> byDay(Iterable<LogEntry> entries) {
  final days = <DateTime, List<LogEntry>>{};
  for (final e in entries) {
    days.putIfAbsent(_day(started(e)), () => []).add(e);
  }
  final out = days.entries.map((d) => (d.key, d.value)).toList()
    ..sort((a, b) => b.$1.compareTo(a.$1));
  return out;
}

/// «Hoy · miércoles, 28 de octubre», «Ayer · martes, 27 de octubre», «lunes,
/// 26 de octubre»; another year says it.
String dayTitle(AppLocalizations l, DateTime day, {DateTime? now}) {
  final today = _day(now ?? DateTime.now());
  final name = longDay(l, day, year: day.year != today.year);
  if (day == today) return '${l.logsToday} · $name';
  if (day == _dayBefore(today)) return '${l.logsYesterday} · $name';
  return name;
}

/// «10:05 – 11:02», or «10:42 – ahora» while it goes on.
String timeRange(AppLocalizations l, LogEntry e) {
  final hour = timeFormat(l);
  final end = ended(e);
  return '${hour.format(started(e))} – '
      '${end == null ? l.logsNow : hour.format(end)}';
}

/// When it began, in a few words: «hoy 10:05», «ayer 18:10», «26 oct,
/// 11:05».
String whenText(AppLocalizations l, LogEntry e, {DateTime? now}) {
  final at = started(e);
  final today = _day(now ?? DateTime.now());
  final day = _day(at);
  final time = timeFormat(l).format(at);
  if (day == today) return l.todayAt(time);
  if (day == _dayBefore(today)) return l.yesterdayAt(time);
  return '${shortDate(l, at)}, $time';
}

/// «42 min» or «1 h 45 min»; a session still going says so far.
String lengthText(AppLocalizations l, LogEntry e) =>
    durationText(l, logLength(e));

/// A moment of a recording: «6:52», «1:02:10».
String clockText(double seconds) {
  final s = seconds.isFinite ? seconds.floor().clamp(0, 1 << 31) : 0;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = (s % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$sec' : '$m:$sec';
}
