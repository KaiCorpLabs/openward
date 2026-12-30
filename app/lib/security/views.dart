import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../identities/identities.dart';
import '../keys/keys.dart';
import '../known_hosts/known_hosts_page.dart';
import '../logs/log_viewer.dart';
import '../logs/logs.dart';
import '../snippets/snippets.dart';
import '../tabs/tabs.dart';
import '../tunnels/tunnels.dart';
import '../workspaces/workspaces.dart';

/// Everything that shows what the vault holds reads it again: it changed,
/// or it is open again and may have changed while it was locked. What
/// nobody has asked for yet is read when it is. After a change the core
/// [told] of, the hosts may be read already.
void refreshVaultViews(WidgetRef ref, {bool told = false}) {
  final library = ref.read(libraryProvider.notifier);
  told ? library.catchUp() : library.refresh();
  ref.read(tabsProvider.notifier).relabel(ref.read(libraryProvider));
  if (ref.read(tunnelBoardProvider.exists)) {
    ref.read(tunnelBoardProvider).refresh();
  }
  if (ref.read(snippetsProvider.exists)) {
    ref.read(snippetsProvider.notifier).refresh();
  }
  if (ref.read(identitiesProvider.exists)) {
    ref.read(identitiesProvider.notifier).refresh();
  }
  if (ref.read(keysProvider.exists)) {
    ref.read(keysProvider.notifier).refresh();
  }
  if (ref.read(workspacesProvider.exists)) {
    ref.read(workspacesProvider.notifier).refresh();
  }
  ref.invalidate(knownHostCountProvider);
}

/// What was read of the session logs goes when the vault locks: it is what
/// was on the servers' screens, already decrypted.
void clearLogViews(WidgetRef ref) {
  if (ref.read(logViewerProvider.exists)) {
    ref.read(logViewerProvider.notifier).lock();
  }
  if (ref.read(logsProvider.exists)) ref.read(logsProvider.notifier).clear();
}

/// They are read again, and the recording being watched is back.
void restoreLogViews(WidgetRef ref) {
  ref.invalidate(logsConfigProvider);
  if (ref.read(logsProvider.exists)) ref.read(logsProvider.notifier).refresh();
  if (ref.read(logViewerProvider.exists)) {
    ref.read(logViewerProvider.notifier).unlock();
  }
}
