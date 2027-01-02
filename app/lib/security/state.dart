import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../core/vault_state.dart';
import '../ui/notices.dart' show appNavigator;

/// Whether the vault currently needs a master password (device-only "Later"
/// state).
final vaultNeedsPasswordProvider = Provider<bool>((ref) {
  ref.watch(securityProvider);
  return ref.read(vaelikProvider).vaultNeedsPassword();
});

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
