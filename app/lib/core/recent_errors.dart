// The errors nothing caught in this run: what a problem report can carry.

import 'package:flutter/foundation.dart';

/// Kept of an error: its type and the places in the code it went through.
/// Never its message, which may name a host, a path or what was typed.
class RecentError {
  RecentError(this.kind, this.places);

  final String kind;
  final List<String> places;
  int times = 0;
  DateTime last = DateTime.fromMillisecondsSinceEpoch(0);

  /// How many times the person had done something when it was last told.
  int _toldAt = 0;

  /// The same, when it last came.
  int _cameAt = 0;

  /// It comes back with nobody doing anything, as what a timer runs does.
  bool _byItself = false;

  @override
  String toString() =>
      '$kind${times > 1 ? ' ×$times' : ''}'
      '${places.isEmpty ? '' : ' · ${places.join(' ‹ ')}'}';
}

/// The last [_most] different errors of this run, the newest last. In
/// memory only: closing the app forgets them.
class RecentErrors {
  static const _most = 10;

  /// An error that comes back by itself sooner than this is still the same
  /// trouble.
  static const _same = Duration(seconds: 5);

  final _errors = <String, RecentError>{};

  @visibleForTesting
  DateTime Function() now = DateTime.now;

  /// Clicks, taps and keys so far.
  int _actions = 0;

  /// The person did something: what fails now is the answer to that.
  void acted() => _actions++;

  List<RecentError> get all => [..._errors.values];

  /// Notes the error, and returns it if it is news: the same one again within
  /// seconds of its last time is not, unless the person did something since
  /// it was told. Of one that has come back by itself, not even then: closing
  /// its notice would be enough to bring it back. Nor `inFrame`: a frame that
  /// fails to paint fails again on the next, whoever asked for it.
  RecentError? add(Object error, StackTrace? stack, {bool inFrame = false}) {
    final kind = '${error.runtimeType}';
    final places = _places(stack);
    final key = '$kind ${places.join()}';
    final e = _errors.remove(key) ?? RecentError(kind, places);
    final at = now();
    final later = at.difference(e.last) > _same;
    e._byItself = !later && (e._byItself || _actions == e._cameAt);
    final news = later || (!inFrame && !e._byItself && _actions != e._toldAt);
    e
      ..times += 1
      .._cameAt = _actions
      ..last = at;
    if (news) e._toldAt = _actions;
    _errors[key] = e;
    if (_errors.length > _most) _errors.remove(_errors.keys.first);
    return news ? e : null;
  }

  @visibleForTesting
  void clear() => _errors.clear();

  /// The first places of the stack in the app's own code, or in any
  /// package's: `package:` addresses, which carry no path of this machine.
  static List<String> _places(StackTrace? stack) {
    final all = RegExp(r'package:[^\s)]+')
        .allMatches('${stack ?? ''}')
        .map((m) => m[0]!);
    final own = all.where((p) => p.startsWith('package:vaelik/'));
    return (own.isEmpty ? all : own).take(3).toList();
  }
}

final recentErrors = RecentErrors();
