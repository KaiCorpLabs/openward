import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../core/vault_changes.dart';
import '../tabs/tabs.dart' show tabsProvider;

/// How many host keys are trusted, for the library's counter. Asked again
/// with the vault, which keeps those trusted here, and when a tab opens or
/// closes: OpenSSH's file counts too, and nobody tells of it. Off the UI
/// thread, without matching them to hosts.
class KnownHostCount extends AsyncNotifier<int> {
  @override
  Future<int> build() {
    ref.watch(vaultChangesProvider);
    ref.watch(tabsProvider.select((s) => s.tabs.length));
    return ref.watch(vaelikProvider).knownHostCount();
  }

  /// OpenSSH's file was changed here.
  void readFiles() => ref.invalidateSelf();
}

final knownHostCountProvider = AsyncNotifierProvider<KnownHostCount, int>(
  KnownHostCount.new,
);
