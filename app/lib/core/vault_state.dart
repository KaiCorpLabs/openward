// Whether the vault is open, as the core tells it.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../src/rust/api/security.dart';
import 'providers.dart';

bool vaultVisible(SecurityView view) =>
    !view.onboardingRequired && vaultPhaseOpen(view.phase);

class SecurityNotifier extends Notifier<SecurityView> {
  @override
  SecurityView build() {
    final app = ref.read(vaelikProvider);
    _lock = app.lockVault;
    final subscription = app.watchSecurity().listen((view) => state = view);
    ref.onDispose(subscription.cancel);
    return app.securityState();
  }

  late Future<void> Function() _lock;

  Future<void> lock() => _lock();

  /// As it is right now, without waiting for the core to tell it.
  void sync() => state = ref.read(vaelikProvider).securityState();
}

final securityProvider = NotifierProvider<SecurityNotifier, SecurityView>(
  SecurityNotifier.new,
);

/// Completes once the vault is open and in view: at once if it is.
Future<void> vaultInView(ProviderContainer container) async {
  final open = Completer<void>();
  final watch = container.listen(securityProvider, (_, view) {
    if (vaultVisible(view) && !open.isCompleted) open.complete();
  }, fireImmediately: true);
  await open.future;
  watch.close();
}
