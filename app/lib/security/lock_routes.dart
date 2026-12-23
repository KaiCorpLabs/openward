// What locking closes of what is open over the window. Everything else
// (an editor half filled in, a page of settings) stays hidden behind the
// lock and is back when it opens (spec/vault-session-v1.md).

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../tabs/prompt_card.dart';
import 'backups.dart';
import 'recovery.dart';
import 'settings.dart';
import 'unlock.dart';

/// Marks a dialog that goes when the vault locks, for what [holdsSecret]
/// cannot tell by itself: a private key pasted in plain sight, a question
/// that is asked again from the lock screen.
class ClosesOnLock extends StatelessWidget {
  const ClosesOnLock({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// Whether there is something under `context` that is not to outlive the
/// lock, not even hidden: the recovery kit, a password being asked for or
/// chosen, a copy of the vault being exported.
bool holdsSecret(BuildContext context) {
  var found = false;
  void look(Element e) {
    if (found) return;
    found = switch (e.widget) {
      VaultSetup() ||
      VaultPasswordChange() ||
      VaultBackupDialog() ||
      VaultSecretField() ||
      PromptCard() ||
      ClosesOnLock() => true,
      // Any other password: a key's passphrase, a security key's PIN.
      EditableText(:final obscureText) => obscureText,
      _ => false,
    };
    if (!found) e.visitChildren(look);
  }

  context.visitChildElements(look);
  return found;
}

/// Follows what is open on the app's navigator, to close what holds a
/// secret when the vault locks.
class LockRoutes extends NavigatorObserver {
  /// The oldest first: the window itself, then what is over it.
  final _routes = <Route<dynamic>>[];
  bool _locked = false;

  /// While `true`, what holds a secret closes as soon as it opens: what
  /// was going on when it locked may still get to open something.
  set locked(bool locked) {
    _locked = locked;
    if (locked) _soon();
  }

  /// The one in front.
  Route<dynamic>? get front => _routes.lastOrNull;

  /// After the frame: it has drawn what it holds by then, and nothing is
  /// taken away while the tree is being built.
  void _soon() => WidgetsBinding.instance
    ..addPostFrameCallback((_) => _closeSecrets())
    ..ensureVisualUpdate();

  /// The first that holds a secret and those over it, which it opened (the
  /// question of whether to replace the kit, say). Who waits for them gets
  /// what Esc gives.
  void _closeSecrets() {
    final first = _routes.indexWhere(
      (r) => switch (r) {
        ModalRoute(:final subtreeContext?) => holdsSecret(subtreeContext),
        _ => false,
      },
      1,
    );
    if (first < 0) return;
    for (final r in _routes.sublist(first).reversed) {
      if (r.isActive) navigator?.removeRoute(r);
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.add(route);
    if (_locked) _soon();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _routes.remove(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _routes.remove(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final at = oldRoute == null ? -1 : _routes.indexOf(oldRoute);
    if (newRoute == null) return;
    at < 0 ? _routes.add(newRoute) : _routes[at] = newRoute;
    if (_locked) _soon();
  }
}

final lockRoutesProvider = Provider<LockRoutes>((ref) => LockRoutes());
