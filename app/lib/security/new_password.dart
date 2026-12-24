import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/security.dart';
import '../ui/tokens.dart';
import 'unlock.dart';

/// A new master password, typed twice. As it is typed it says how good it
/// is and what it lacks for the vault to take it, which only the core
/// decides: [onEnough] tells each change of that.
class NewPasswordFields extends ConsumerStatefulWidget {
  const NewPasswordFields({
    required this.label,
    required this.password,
    required this.confirmation,
    required this.onEnough,
    this.enabled = true,
    this.onSubmitted,
    super.key,
  });

  final String label;
  final TextEditingController password;
  final TextEditingController confirmation;
  final ValueChanged<bool> onEnough;
  final bool enabled;
  final VoidCallback? onSubmitted;

  @override
  ConsumerState<NewPasswordFields> createState() => _NewPasswordFieldsState();
}

class _NewPasswordFieldsState extends ConsumerState<NewPasswordFields> {
  /// Of what is typed; null while there is nothing.
  PasswordStrength? _strength;
  Timer? _debounce;

  /// The last text to measure: what an earlier one comes to is late.
  int _asked = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _typed(String text) {
    final asked = ++_asked;
    _debounce?.cancel();
    if (text.isEmpty) return _tell(null);
    final app = ref.read(openWardProvider);
    _debounce = Timer(const Duration(milliseconds: 250), () async {
      PasswordStrength? strength;
      try {
        strength = await app.passwordStrength(password: text);
      } on Object {
        // It is not to be measured: nor to be used, then.
      }
      if (mounted && asked == _asked) _tell(strength);
    });
  }

  void _tell(PasswordStrength? strength) {
    setState(() => _strength = strength);
    widget.onEnough(strength?.enough ?? false);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        VaultSecretField(
          fieldKey: const ValueKey('vault.newPassword'),
          controller: widget.password,
          enabled: widget.enabled,
          maxLength: 128,
          counterText: '',
          label: widget.label,
          onChanged: _typed,
        ),
        const SizedBox(height: OwSpace.s4),
        _Meter(_strength),
        const SizedBox(height: OwSpace.s6),
        VaultSecretField(
          fieldKey: const ValueKey('vault.confirmPassword'),
          controller: widget.confirmation,
          enabled: widget.enabled,
          maxLength: 128,
          counterText: '',
          label: l.vaultConfirmPassword,
          onSubmitted: (_) => widget.onSubmitted?.call(),
        ),
      ],
    );
  }
}

/// How strong it is, with the least that is taken marked, and in words.
class _Meter extends StatelessWidget {
  const _Meter(this.strength);
  final PasswordStrength? strength;

  static const _steps = 4;

  /// The core takes what gets this far.
  static const _least = 3;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final ow = owOf(context);
    final c = ow.colors;
    final s = strength;
    final enough = s?.enough ?? false;
    // Something typed shows; what is not taken stays short of the mark,
    // though it only lacks length.
    final reached = s == null
        ? 0
        : enough
        ? s.score.clamp(_least, _steps)
        : s.score.clamp(1, _least - 1);
    final said = switch (s) {
      null => l.vaultPasswordHint,
      _ when s.length < s.least => l.vaultStrengthShort(s.least - s.length),
      _ when !enough => l.vaultStrengthWeak,
      _ when reached < _steps => l.vaultStrengthGood,
      _ => l.vaultStrengthStrong,
    };
    final small = TextStyle(fontSize: OwText.small, color: c.textMuted);
    return Semantics(
      label: l.vaultStrength,
      value: said,
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              spacing: OwSpace.s1,
              children: [
                for (var i = 0; i < _steps; i++)
                  Expanded(
                    child: Container(
                      height: OwSpace.s2,
                      decoration: BoxDecoration(
                        color: i >= reached
                            ? c.border
                            : enough
                            ? c.accent
                            : c.warn,
                        borderRadius: BorderRadius.circular(ow.shape.round),
                      ),
                    ),
                  ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  flex: _least,
                  child: Text(
                    l.vaultStrengthLeast,
                    textAlign: TextAlign.end,
                    style: small,
                  ),
                ),
                const Spacer(flex: _steps - _least),
              ],
            ),
            Text(said, style: small),
          ],
        ),
      ),
    );
  }
}
