import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../core/ssh_files.dart';
import '../core/vault_changes.dart';
import '../keys/keys.dart' show isStoredKey;
import '../l10n/formats.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/app.dart';
import '../src/rust/api/identities.dart';
import '../src/rust/api/vault.dart';
import '../ui/widgets.dart';

/// The identities, with their keys as this machine has them. They count the
/// hosts that use them: any change to the vault may be theirs.
class IdentitiesNotifier extends AsyncNotifier<List<IdentityView>> {
  @override
  Future<List<IdentityView>> build() {
    ref.listen(vaultChangesProvider, (_, _) => readFiles());
    ref.listen(sshFilesProvider, (_, _) => readFiles());
    return ref.read(vaelikProvider).identities();
  }

  /// Also for a page that opens, or that tries again: they may have changed
  /// outside this app.
  void readFiles() {
    if (vaultOpen(ref.read(vaelikProvider))) ref.invalidateSelf();
  }
}

final identitiesProvider =
    AsyncNotifierProvider<IdentitiesNotifier, List<IdentityView>>(
      IdentitiesNotifier.new,
    );

/// What is asked of the core about identities, and what changes them. Not
/// in [IdentitiesNotifier]: asking for that reads them all.
///
/// Take it before the first `await`: by the time it is needed the widget
/// may be gone, and its `ref` with it.
class IdentitiesRepository {
  IdentitiesRepository(this._ref);

  final Ref _ref;

  Vaelik get _app => _ref.read(vaelikProvider);
  VaultChanges get _changes => _ref.read(vaultChangesProvider.notifier);

  Future<IdentityView> identity(String id) => _app.identity(id: id);

  /// The groups and hosts as they would be if exactly `choosers` chose the
  /// identity; null with the vault locked, which is not that there are none.
  List<IdentityUseRow>? identityUse(String id, List<String> choosers) {
    final app = _app;
    return vaultOpen(app)
        ? app.identityUse(identityId: id, choosers: choosers)
        : null;
  }

  /// Returns its id.
  Future<String> create(IdentitySpec spec) =>
      _changes.write((app) => app.createIdentity(spec: spec));

  /// Saves `spec` over `old`, as it was read. What changed meanwhile and what
  /// was changed here go together; only the same field fails.
  Future<void> update(IdentityView old, IdentitySpec spec) => _changes.write(
    (app) => app.updateIdentity(
      id: old.id,
      rev: old.rev,
      spec: spec,
      base: old.spec,
    ),
  );

  /// Has exactly `choosers`, groups and hosts, choose it.
  Future<int> use(String id, List<String> choosers) => _changes.write(
    (app) => app.useIdentity(identityId: id, choosers: choosers),
  );

  Future<void> delete(String id) => _changes.write((app) => app.delete(id: id));
}

final identitiesRepositoryProvider = Provider<IdentitiesRepository>(
  IdentitiesRepository.new,
);

IdentityView? identityById(List<IdentityView> all, String id) =>
    all.where((i) => i.id == id).firstOrNull;

/// `/Users/ana/.ssh/deploy` as `~/.ssh/deploy`, and on Windows
/// `C:\Users\ana\.ssh\deploy` (or with `/`) too. The core reads `~/` on
/// every system.
String tildePath(String path, {String? home}) {
  final h =
      home ??
      Platform.environment['HOME'] ??
      Platform.environment['USERPROFILE'];
  if (h == null || h.isEmpty) return path;
  final windows = h.contains(r'\') || RegExp('^[A-Za-z]:').hasMatch(h);
  String norm(String p) => windows ? p.replaceAll(r'\', '/') : p;
  final base = norm(h).replaceFirst(RegExp(r'/+$'), '');
  final full = norm(path);
  bool same(String a, String b) =>
      windows ? a.toLowerCase() == b.toLowerCase() : a == b;
  if (same(full, base)) return '~';
  if (full.length > base.length &&
      full[base.length] == '/' &&
      same(full.substring(0, base.length), base)) {
    return '~/${full.substring(base.length + 1)}';
  }
  return path;
}

/// The last part of a path: `deploy_ed25519`.
String baseName(String path) {
  final parts = path.split(RegExp(r'[/\\]'));
  return parts.lastWhere((p) => p.isNotEmpty, orElse: () => path);
}

/// `SHA256:4vQmT…Lk2c`.
String shortFingerprint(String fingerprint) {
  const tag = 'SHA256:';
  final body = fingerprint.startsWith(tag)
      ? fingerprint.substring(tag.length)
      : fingerprint;
  if (body.length <= 12) return fingerprint;
  return '$tag${body.substring(0, 5)}…${body.substring(body.length - 4)}';
}

/// What a key is, under its path: `Ed25519 · SHA256:4vQm…Lk2c · ana@laptop`,
/// or why that is not known.
String keyDetail(AppLocalizations l, KeyView k) => switch (k.state) {
  KeyStateKind.missing =>
    isStoredKey(k.path) ? l.storedKeyMissing : l.keyMissing,
  KeyStateKind.damaged => l.keyDamaged,
  KeyStateKind.noPublicHalf => l.keyNoPublicHalf,
  KeyStateKind.perHost => l.keyPerHost,
  KeyStateKind.found => [
    ?k.algorithm,
    if (k.fingerprint != null) shortFingerprint(k.fingerprint!),
    ?k.comment,
  ].join(' · '),
};

/// What a key of the vault is when its name is not known: a reference to
/// it says nothing.
String storedKeyKind(AppLocalizations l, String path) =>
    path.startsWith('enclave:') ? l.enclaveStored : l.vaultStoredKey;

/// Why `k` cannot be used by the `hosts` that have it, and what to do. A
/// file can be copied here; a key of the vault or of the Secure Enclave
/// cannot.
String keyWarning(AppLocalizations l, KeyView k, int hosts) =>
    k.state == KeyStateKind.damaged
    ? l.storedKeyDamagedWarning(hosts)
    : isStoredKey(k.path)
    ? l.storedKeyMissingWarning(hosts)
    : l.keyMissingWarning(k.path, hosts);

/// Days left to a certificate that runs out within a week (1 on its last
/// day); null if it has run out, never does, or has longer.
int? certificateDaysLeft(int? untilMs, {DateTime? now}) {
  if (untilMs == null) return null;
  final left = untilMs - (now ?? DateTime.now()).millisecondsSinceEpoch;
  if (left <= 0 || left > const Duration(days: 7).inMilliseconds) return null;
  return (left / Duration.millisecondsPerDay).ceil();
}

/// A key's certificate as a pill: `plain`, or in warm when it has run
/// out or runs out within a week.
Pill certificatePill(
  AppLocalizations l, {
  required bool expired,
  required int? untilMs,
  required String plain,
  PillTone tone = PillTone.accent,
}) {
  final soon = expired ? null : certificateDaysLeft(untilMs);
  return expired
      ? Pill(l.certificateExpired, tone: PillTone.warm)
      : soon != null
      ? Pill(l.certExpiresIn(soon), tone: PillTone.warm)
      : Pill(plain, tone: tone);
}

/// When a certificate runs out, as a date: `30 nov 2026`.
String certDate(AppLocalizations l, CertView c) {
  final ms = c.validBeforeMs;
  if (ms == null) return l.certForever;
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return shortDate(l, d, year: d.year != DateTime.now().year);
}

String agentText(AppLocalizations l, IdentitySpec s) => switch (s.agent) {
  AgentKind.system => l.agentSystem,
  AgentKind.off => l.agentNone,
  AgentKind.socket => l.agentOtherSocket,
};

/// `deploy · deploy_ed25519 y 1 más`, for pickers.
String identitySummary(AppLocalizations l, IdentityView i) {
  final files = i.spec.identityFiles;
  String name(String path) => isStoredKey(path)
      ? i.keys.where((k) => k.path == path).firstOrNull?.name ??
            storedKeyKind(l, path)
      : baseName(path);
  final keys = switch (files.length) {
    0 => l.usualKeys,
    1 => name(files.first),
    _ => l.nameAndMore(name(files.first), files.length - 1),
  };
  return [?i.spec.user, keys].join(' · ');
}

/// The key is not here, or cannot be read: nobody logs in with it.
bool isUnusable(KeyView k) =>
    k.state == KeyStateKind.missing || k.state == KeyStateKind.damaged;

/// The keys of `i` that cannot be used on this machine.
List<KeyView> missingKeys(IdentityView i) => i.keys.where(isUnusable).toList();

/// `i` where it is chosen: what it brings, or that a key of its cannot be
/// used. Only a file can be missing on one machine and not on another.
String identityNote(AppLocalizations l, IdentityView i) {
  final missing = missingKeys(i);
  final user = i.spec.user ?? '';
  return missing.isEmpty
      ? identitySummary(l, i)
      : missing.any((k) => isStoredKey(k.path))
      ? l.identityKeyUnusable(user)
      : l.identityKeyMissingHere(user);
}

/// `A`, `A y B`, `A, B y 3 más`.
String namesText(AppLocalizations l, List<String> names) =>
    switch (names.length) {
      0 => '',
      1 => names.first,
      2 => l.twoNames(names[0], names[1]),
      _ => l.namesAndMore('${names[0]}, ${names[1]}', names.length - 2),
    };

/// `Grupo Producción y bastion · 6 hosts`, or nobody.
String usedByText(AppLocalizations l, IdentityView i) {
  final names = [for (final g in i.groups) l.groupNamed(g), ...i.hosts];
  if (names.isEmpty) return l.usedByNobody;
  return '${namesText(l, names)} · ${l.hostCountText(i.hostCount)}';
}
