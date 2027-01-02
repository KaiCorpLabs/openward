// «Use on…»: which groups and hosts end up with an identity, as the dialog
// tells it before it is saved.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/identities/use_identity.dart';
import 'package:vaelik/src/rust/api/identities.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/ui/widgets.dart';

import 'key_fakes.dart' show keyed, pump;
import 'lock_fakes.dart';

typedef _Host = ({String? group, String? own, String? user});

/// The identity of the dialog, by name.
const _this = 'deploy';

/// One group, `prod`, and its hosts and others. A group passes an identity
/// on to those of its hosts that choose none.
class _Core extends LockCore {
  _Core({this.choosers = const {}, this.groupHas});

  /// Who chooses [_this] in the vault.
  Set<String> choosers;

  /// What `prod` chooses, when it is another one.
  final String? groupHas;

  static const _hosts = <String, _Host>{
    'web': (group: 'prod', own: null, user: null),
    'api': (group: 'prod', own: null, user: 'root'),
    'old': (group: 'prod', own: 'legacy', user: null),
    'db': (group: null, own: null, user: null),
  };

  /// The identity of a host and the group that gives it, if [ticked] choose
  /// [_this].
  (String?, String?) _of(String id, Set<String> ticked) {
    final h = _hosts[id]!;
    if (ticked.contains(id)) return (_this, null);
    if (h.own != null) return (h.own, null);
    if (h.group case final g?) {
      if (ticked.contains(g)) return (_this, g);
      if (groupHas != null) return (groupHas, g);
    }
    return (null, null);
  }

  @override
  List<IdentityUseRow> identityUse({
    required String identityId,
    required List<String> choosers,
  }) {
    final ticked = {...choosers};
    final group = this.choosers.contains('prod') ? _this : groupHas;
    return [
      IdentityUseRow(
        id: 'prod',
        isGroup: true,
        label: 'prod',
        chooses: ticked.contains('prod'),
        hostCount: 3,
        now: group,
        nowIsThis: group == _this,
        nowNone: false,
        after: false,
      ),
      for (final MapEntry(key: id, value: h) in _hosts.entries)
        if ((_of(id, this.choosers), _of(id, ticked)) case (
          (final now, final from),
          (final after, final by),
        ))
          IdentityUseRow(
            id: id,
            isGroup: false,
            label: id,
            groupLabel: h.group,
            chooses: ticked.contains(id),
            hostCount: 0,
            now: now,
            nowIsThis: now == _this,
            nowFromGroup: from,
            nowNone: false,
            after: after == _this,
            afterFromGroup: after == _this ? by : null,
            ownUser: h.user,
          ),
    ];
  }

  VaultError? failure;

  /// What was saved, each time.
  final applied = <Set<String>>[];
  @override
  Future<int> useIdentity({
    required String identityId,
    required List<String> choosers,
  }) async {
    if (failure case final e?) throw e;
    expect(identityId, 'the-id');
    applied.add({...choosers});
    tellChange();
    return choosers.length;
  }
}

Future<void> _open(WidgetTester t, _Core core) async {
  final identity = IdentityView(
    id: 'the-id',
    rev: BigInt.one,
    spec: const IdentitySpec(label: _this),
    keys: const [],
    groups: const [],
    hosts: const [],
    chooserIds: [...core.choosers],
    hostCount: 0,
  );
  await pump(
    t,
    core,
    Consumer(
      builder: (context, ref, _) => TextButton(
        onPressed: () => showUseIdentity(context, ref, identity),
        child: const Text('open'),
      ),
    ),
  );
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, String key) async {
  await t.tap(keyed(key));
  await t.pumpAndSettle();
}

bool _ticked(WidgetTester t, String label) => t
    .widget<Checkbox>(
      find.descendant(of: keyed('use.$label'), matching: find.byType(Checkbox)),
    )
    .value!;

/// What the row of [label] says.
Finder _says(String label, String text) => find.descendant(
  of: keyed('use.$label'),
  matching: find.textContaining(text),
);

/// The badge of its row; none, null.
String? _badge(WidgetTester t, String label) {
  final pill = find.descendant(
    of: keyed('use.$label'),
    matching: find.byType(Pill),
  );
  return pill.evaluate().isEmpty ? null : t.widget<Pill>(pill).text;
}

void main() {
  testWidgets('a ticked group ticks its hosts, which cannot be touched', (
    t,
  ) async {
    final core = _Core();
    await _open(t, core);
    expect(find.text('No host changes · none will use it'), findsOneWidget);
    await _tap(t, 'use.prod');
    for (final host in ['web', 'api']) {
      expect(_ticked(t, host), isTrue);
      expect(_says(host, 'Inherits it from prod'), findsOneWidget);
    }
    // One that chooses its own does not take the group's.
    expect(_ticked(t, 'old'), isFalse);
    expect(_ticked(t, 'db'), isFalse);
    expect(find.text('2 hosts change · 2 will use it'), findsOneWidget);

    await _tap(t, 'use.web');
    expect(_ticked(t, 'web'), isTrue);
    await _tap(t, 'identity.use.apply');
    expect(core.applied, [
      {'prod'},
    ]);
    expect(keyed('identity.use.apply'), findsNothing);
  });

  testWidgets('the group unticked, its hosts are again their own', (t) async {
    final core = _Core();
    await _open(t, core);
    await _tap(t, 'use.prod');
    await _tap(t, 'use.prod');
    expect(_ticked(t, 'web'), isFalse);
    await _tap(t, 'use.web');
    expect(find.text('1 host changes · 1 will use it'), findsOneWidget);
    await _tap(t, 'identity.use.apply');
    expect(core.applied, [
      {'web'},
    ]);
  });

  testWidgets('what the filter hides is counted and saved too', (t) async {
    final core = _Core();
    await _open(t, core);
    await _tap(t, 'use.db');
    await t.enterText(find.byType(TextField), 'PROD');
    await t.pumpAndSettle();
    // By its group's name as well.
    expect(keyed('use.web'), findsOneWidget);
    expect(keyed('use.db'), findsNothing);
    await _tap(t, 'use.web');
    expect(find.text('2 hosts change · 2 will use it'), findsOneWidget);
    await _tap(t, 'identity.use.apply');
    expect(core.applied, [
      {'db', 'web'},
    ]);
  });

  testWidgets('each host says what becomes of it', (t) async {
    await _open(t, _Core(choosers: {'db'}, groupHas: 'team'));
    expect(_says('web', 'Now: team, from the group prod'), findsOneWidget);
    expect(_says('old', 'Now: legacy'), findsOneWidget);
    expect(_says('db', 'Already uses it'), findsOneWidget);
    expect(
      [for (final h in _Core._hosts.keys) _badge(t, h)],
      [null, null, null, null],
    );
    expect(_says('api', 'its own user'), findsNothing);

    await _tap(t, 'use.prod');
    await _tap(t, 'use.db');
    expect(_badge(t, 'web'), 'changes');
    expect(_badge(t, 'old'), isNull);
    expect(_badge(t, 'db'), 'leaves it');
    // The user of the identity is not the one it logs in with.
    expect(_says('api', 'its own user (root)'), findsOneWidget);
    expect(_says('web', 'its own user'), findsNothing);
    expect(find.text('3 hosts change · 2 will use it'), findsOneWidget);
  });

  testWidgets('a host without an identity gets a new one', (t) async {
    await _open(t, _Core());
    expect(_says('db', 'No identity'), findsOneWidget);
    await _tap(t, 'use.db');
    expect(_badge(t, 'db'), 'new');
  });

  testWidgets('a failure is said, and what was ticked is still there', (
    t,
  ) async {
    final core = _Core()
      ..failure = const VaultError(
        kind: VaultErrorKind.storage,
        message: 'full',
      );
    await _open(t, core);
    await _tap(t, 'use.db');
    await _tap(t, 'identity.use.apply');
    expect(
      find.text('Could not save: the disk did not take it'),
      findsOneWidget,
    );
    expect(_ticked(t, 'db'), isTrue);

    core.failure = null;
    await _tap(t, 'identity.use.apply');
    expect(core.applied, [
      {'db'},
    ]);
    expect(keyed('identity.use.apply'), findsNothing);
  });

  testWidgets('cancelled, nothing is saved', (t) async {
    final core = _Core();
    await _open(t, core);
    await _tap(t, 'use.prod');
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(keyed('identity.use.apply'), findsNothing);
    expect(core.applied, isEmpty);
  });
}
