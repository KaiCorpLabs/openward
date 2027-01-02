import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logs/log_viewer.dart';
import '../logs/logs.dart';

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
