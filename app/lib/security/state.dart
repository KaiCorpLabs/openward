import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart' show appNavigator;
import '../core/providers.dart';
import '../src/rust/api/security.dart';

bool vaultVisible(SecurityView view) =>
    !view.onboardingRequired && vaultPhaseOpen(view.phase);

class SecurityNotifier extends Notifier<SecurityView> {
  @override
  SecurityView build() {
    final app = ref.read(openWardProvider);
    final subscription = app.watchSecurity().listen((view) => state = view);
    ref.onDispose(subscription.cancel);
    return app.securityState();
  }

  /// As it is right now, without waiting for the core to tell it.
  void sync() => state = ref.read(openWardProvider).securityState();
}

final securityProvider = NotifierProvider<SecurityNotifier, SecurityView>(
  SecurityNotifier.new,
);

/// Whether the vault currently needs a master password (device-only "Later"
/// state).
final vaultNeedsPasswordProvider = Provider<bool>((ref) {
  ref.watch(securityProvider);
  return ref.read(openWardProvider).vaultNeedsPassword();
});

/// Completes once the vault is open and in view: at once if it is.
Future<void> vaultInView(ProviderContainer container) async {
  final open = Completer<void>();
  final watch = container.listen(securityProvider, (_, view) {
    if (vaultVisible(view) && !open.isCompleted) open.complete();
  }, fireImmediately: true);
  await open.future;
  watch.close();
}

/// The navigator of what covers the app while the vault is locked, and the
/// one of the first steps with a vault.
final lockNavigator = GlobalKey<NavigatorState>(debugLabel: 'lock');
final onboardingNavigator = GlobalKey<NavigatorState>(debugLabel: 'onboarding');

/// Where a question of the app as a whole (whether to quit) is seen now:
/// over the window, or over what covers it.
BuildContext? get questionsContext =>
    lockNavigator.currentContext ??
    onboardingNavigator.currentContext ??
    appNavigator.currentContext;
