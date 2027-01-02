import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../src/rust/api/app.dart';
import '../src/rust/api/security.dart' show VaultPhase;

/// The core, opened in `main` (or by a test) and injected with an override.
final vaelikProvider = Provider<Vaelik>(
  (ref) => throw UnimplementedError('override vaelikProvider'),
);

/// Whether the core gives what the vault holds in this phase.
bool vaultPhaseOpen(VaultPhase phase) =>
    phase == VaultPhase.legacy || phase == VaultPhase.unlocked;

/// Whether the vault can be read right now. While it cannot the core
/// answers with nothing, which is not the same as there being nothing:
/// what is on hand stays until it opens and everything is read again.
bool vaultOpen(Vaelik app) => vaultPhaseOpen(app.securityState().phase);

/// The `ssh_config` to import from; null for the user's `~/.ssh/config`.
/// Tests point it at a file of their own.
final sshConfigFileProvider = Provider<String?>((ref) => null);

/// Termius's key instead of the keychain's (tests).
final termiusKeyProvider = Provider<List<int>?>((ref) => null);
