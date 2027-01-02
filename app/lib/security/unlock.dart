import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/platform.dart';
import '../core/providers.dart';
import '../core/vault_state.dart';
import '../l10n/l10n.dart';
import '../ui/announce.dart';
import '../ui/notices.dart';
import '../ui/themes.dart';
import '../ui/tokens.dart';
import '../ui/vaelik_mark.dart';
import '../ui/widgets.dart';
import '../ui/wolf.dart';
import '../window/chrome.dart';
import '../src/rust/api/app.dart';
import '../src/rust/api/security.dart';
import '../src/rust/api/vault.dart';
import 'failure.dart';

/// Returns the active [OwTheme], falling back to the matching default theme
/// when a widget is mounted without [OwTheme] (for example in unit tests).
OwTheme owOf(BuildContext context) =>
    Theme.of(context).extension<OwTheme>() ??
    (Theme.of(context).brightness == Brightness.dark
        ? OwThemes.grafito
        : OwThemes.papel);

/// A secret text field (password or recovery kit) with an accessible
/// visibility toggle.
class VaultSecretField extends StatefulWidget {
  const VaultSecretField({
    super.key,
    this.fieldKey,
    required this.controller,
    required this.label,
    this.enabled = true,
    this.focusNode,
    this.autofocus = false,
    this.maxLength,
    this.counterText,
    this.onChanged,
    this.onSubmitted,
  });

  final Key? fieldKey;
  final TextEditingController controller;
  final String label;
  final bool enabled;
  final FocusNode? focusNode;
  final bool autofocus;
  final int? maxLength;
  final String? counterText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  State<VaultSecretField> createState() => _VaultSecretFieldState();
}

class _VaultSecretFieldState extends State<VaultSecretField> {
  bool obscure = true;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return TextField(
      key: widget.fieldKey,
      controller: widget.controller,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      enabled: widget.enabled,
      obscureText: obscure,
      enableSuggestions: false,
      autocorrect: false,
      maxLength: widget.maxLength,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      decoration: InputDecoration(
        labelText: widget.label,
        counterText: widget.counterText,
        suffixIcon: IconButton(
          style: IconButton.styleFrom(
            minimumSize: const Size(40, 40),
            padding: EdgeInsets.zero,
          ),
          icon: Icon(
            obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
          ),
          tooltip: obscure ? l.vaultShowPassword : l.vaultHidePassword,
          onPressed: widget.enabled
              ? () => setState(() => obscure = !obscure)
              : null,
        ),
      ),
    );
  }
}

class VaultUnlock extends ConsumerStatefulWidget {
  const VaultUnlock({super.key});
  @override
  ConsumerState<VaultUnlock> createState() => _VaultUnlockState();
}

class _VaultUnlockState extends ConsumerState<VaultUnlock> {
  final password = TextEditingController();
  final focus = FocusNode();
  bool kit = false;
  bool obscure = true;
  bool pending = false;
  String? error;

  /// What the core said, when `error` does not say all of it.
  Object? cause;
  @override
  void dispose() {
    focus.dispose();
    password.clear();
    password.dispose();
    super.dispose();
  }

  Future<void> unlock({bool native = false}) async {
    if (pending) return;
    setState(() {
      pending = true;
      error = null;
      cause = null;
    });
    final app = ref.read(vaelikProvider);
    try {
      if (app.vaultNeedsPassword()) {
        await app.unlockDeviceVault();
      } else if (native) {
        await app.unlockNative();
      } else if (kit) {
        await app.recoverVault(kit: password.text);
      } else {
        await app.unlockVault(password: password.text);
      }
    } on Object catch (failure) {
      if (mounted) _fail(app, failure, native: native);
    } finally {
      if (mounted) {
        password.clear();
        setState(() {
          pending = false;
          obscure = true;
        });
      }
    }
  }

  /// Says why, aloud too, and gives the keyboard back to the field: the
  /// button or a click elsewhere took it, and the next key is another try.
  void _fail(Vaelik app, Object failure, {required bool native}) {
    final why = _why(app, failure, native: native);
    setState(() {
      error =
          why ?? context.l10n.vaultFailed(errorReason(context.l10n, failure));
      cause = why == null ? failure : null;
    });
    if (MediaQuery.supportsAnnounceOf(context)) announce(context, error!);
    focus.requestFocus();
  }

  /// What the vault said: a password that is not the right one is not data
  /// that is damaged, and neither is a system that does not hand its key.
  /// Null if it is none of what this screen knows.
  String? _why(Vaelik app, Object failure, {required bool native}) {
    final l = context.l10n;
    final kind = failure is VaultError ? failure.kind : null;
    switch (kind) {
      case VaultErrorKind.storage || VaultErrorKind.notFound:
        return l.vaultLocalDataError;
      // A key the system gives and does not open the vault is not the one
      // that was put there.
      case VaultErrorKind.systemKey || VaultErrorKind.credential
          when app.vaultNeedsPassword():
        return l.vaultDeviceError;
      case VaultErrorKind.systemKey || VaultErrorKind.credential when native:
        return l.vaultNativeError;
      case VaultErrorKind.credential when kit:
        return l.vaultWrongKit;
      case VaultErrorKind.credential:
        return ref.read(securityProvider).recoveryAvailable
            ? '${l.vaultWrongPassword} ${l.vaultWrongPasswordTryKit}'
            : l.vaultWrongPassword;
      default:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = owOf(context).colors;
    final view = ref.watch(securityProvider);
    final busy = pending || view.phase == VaultPhase.changing;
    final paused = view.phase == VaultPhase.legacyPaused;
    final deviceOnly = ref.read(vaelikProvider).vaultNeedsPassword();
    final topBar = customTitleBar && !ref.watch(fullScreenProvider);
    // A phone has its keyboard up with this.
    final low = touchFirst || MediaQuery.sizeOf(context).height < 620;
    return Material(
      color: c.surface,
      child: Stack(
        children: [
          const Positioned.fill(child: WindowDragArea()),
          SafeArea(
            child: Column(
              children: [
                if (topBar)
                  const SizedBox(height: topBarHeight, child: WindowDragArea()),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(OwSpace.s8),
                      child: SizedBox(
                        width: 420,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Center(
                              child: paused
                                  ? const VaelikMark(size: 56)
                                  : Wolf(
                                      WolfPose.locked,
                                      height: low ? 96 : 132,
                                    ),
                            ),
                            const SizedBox(height: 20),
                            if (!paused) ...[
                              // Which app asks for the password.
                              Text(
                                'Vaelik',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: c.textMuted,
                                ),
                              ),
                              const SizedBox(height: 4),
                            ],
                            Semantics(
                              header: true,
                              child: Text(
                                paused ? 'Vaelik' : l.vaultLocked,
                                textAlign: TextAlign.center,
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineSmall,
                              ),
                            ),
                            if (paused) ...[
                              const SizedBox(height: 8),
                              Text(
                                l.vaultPaused,
                                textAlign: TextAlign.center,
                                style: TextStyle(color: c.textMuted),
                              ),
                            ],
                            const SizedBox(height: 24),
                            if (paused)
                              FilledButton(
                                onPressed: () => ref
                                    .read(vaelikProvider)
                                    .resumeLegacyVault(),
                                child: Text(l.vaultResume),
                              )
                            else if (deviceOnly) ...[
                              Text(
                                Device.mobile
                                    ? l.vaultDeviceWarningMobile
                                    : l.vaultDeviceWarning,
                                style: TextStyle(color: c.textMuted),
                              ),
                              const SizedBox(height: 16),
                              OwBusyButton(
                                busy: busy,
                                onPressed: unlock,
                                label: Device.mobile
                                    ? l.vaultDeviceUnlockMobile
                                    : l.vaultDeviceUnlock,
                                busyLabel: l.vaultBusy,
                              ),
                            ] else ...[
                              TextField(
                                key: const ValueKey('vault.password'),
                                controller: password,
                                focusNode: focus,
                                autofocus: true,
                                obscureText: obscure,
                                enableSuggestions: false,
                                autocorrect: false,
                                maxLength: kit ? 256 : 4096,
                                // Disabled, it would let the keyboard go.
                                readOnly: busy,
                                decoration: InputDecoration(
                                  labelText: kit ? l.vaultKit : l.vaultPassword,
                                  counterText: '',
                                  errorText: error,
                                  errorMaxLines: 6,
                                  suffixIcon: IconButton(
                                    key: const ValueKey(
                                      'vault.password.visibility',
                                    ),
                                    style: IconButton.styleFrom(
                                      minimumSize: const Size(40, 40),
                                      padding: EdgeInsets.zero,
                                    ),
                                    icon: Icon(
                                      obscure
                                          ? Icons.visibility_outlined
                                          : Icons.visibility_off_outlined,
                                    ),
                                    tooltip: obscure
                                        ? l.vaultShowPassword
                                        : l.vaultHidePassword,
                                    onPressed: busy
                                        ? null
                                        : () => setState(
                                            () => obscure = !obscure,
                                          ),
                                  ),
                                ),
                                onSubmitted: (_) => unlock(),
                              ),
                              if (cause case final cause?)
                                Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: DetailsButton(cause),
                                ),
                              const SizedBox(height: 16),
                              OwBusyButton(
                                key: const ValueKey('vault.unlock'),
                                busy: busy,
                                onPressed: unlock,
                                label: l.vaultUnlock,
                                busyLabel: l.vaultBusy,
                              ),
                              if (view.nativeEnabled) ...[
                                const SizedBox(height: 8),
                                OutlinedButton(
                                  onPressed: busy
                                      ? null
                                      : () => unlock(native: true),
                                  child: Text(
                                    nativeLabel(
                                      l,
                                      ref
                                          .read(vaelikProvider)
                                          .nativeProtection(),
                                    ),
                                  ),
                                ),
                              ],
                              if (view.recoveryAvailable) ...[
                                const SizedBox(height: 8),
                                TextButton(
                                  onPressed: busy
                                      ? null
                                      : () {
                                          password.clear();
                                          setState(() {
                                            kit = !kit;
                                            obscure = true;
                                            error = null;
                                            cause = null;
                                          });
                                        },
                                  child: Text(
                                    kit ? l.vaultPassword : l.vaultRecovery,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 16),
                              Text(
                                l.vaultSessions,
                                textAlign: TextAlign.center,
                                style: TextStyle(color: c.textMuted),
                              ),
                            ],
                            // With a field, it is said under it.
                            if (error case final text? when deviceOnly)
                              VaultFailure(text, cause: cause),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String nativeLabel(AppLocalizations l, NativeProtection protection) =>
    switch (protection) {
      NativeProtection.touchId => l.vaultTouchId,
      NativeProtection.windowsHello => l.vaultHello,
      // Face ID or Touch ID on iOS; the fingerprint or the face on Android.
      NativeProtection.biometric =>
        Platform.isIOS ? l.vaultFaceId : l.vaultBiometricAndroid,
      NativeProtection.sessionKeyring => l.vaultKeyring,
      NativeProtection.unsupported => l.vaultNativeEnable,
    };
