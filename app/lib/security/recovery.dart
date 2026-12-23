import 'dart:math';
import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/providers.dart';
import '../core/save_file.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/app.dart';
import '../src/rust/api/vault.dart' show VaultErrorKind;
import '../ui/tokens.dart';
import 'unlock.dart';

/// False when it was written and went nowhere: a phone's sheet was closed.
Future<bool> saveRecoveryPdf(OpenWard app) async {
  final location = await chooseSave(
    datedName('openward-recovery-kit', 'pdf'),
    types: const [
      XTypeGroup(label: 'PDF', extensions: ['pdf']),
    ],
  );
  if (location == null) return true;
  try {
    await app.exportPreparedRecovery(path: location.path);
  } catch (_) {
    await location.cancel();
    rethrow;
  }
  return location.finish();
}

/// No network image, clipboard or semantic string contains this secret.
/// Include the white quiet border returned by Rust even in a dark theme.
class RecoveryQr extends StatelessWidget {
  const RecoveryQr({required this.modules, super.key});
  final List<int> modules;
  @override
  Widget build(BuildContext context) => Semantics(
    label: context.l10n.vaultQrLabel,
    image: true,
    child: Center(
      child: CustomPaint(
        size: const Size.square(224),
        painter: _QrPainter(modules),
      ),
    ),
  );
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.modules);
  final List<int> modules;
  @override
  void paint(Canvas canvas, Size size) {
    final side = sqrt(modules.length).round();
    if (side == 0 || side * side != modules.length) return;
    final scale = size.width / side;
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final ink = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (var i = 0; i < modules.length; i++) {
      if (modules[i] != 0) {
        canvas.drawRect(
          Rect.fromLTWH((i % side) * scale, (i ~/ side) * scale, scale, scale),
          ink,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter oldDelegate) => oldDelegate.modules != modules;
}

class VaultPasswordChange extends ConsumerStatefulWidget {
  const VaultPasswordChange({super.key});
  @override
  ConsumerState<VaultPasswordChange> createState() =>
      _VaultPasswordChangeState();
}

class _VaultPasswordChangeState extends ConsumerState<VaultPasswordChange> {
  final authorization = TextEditingController();
  final password = TextEditingController();
  final confirmation = TextEditingController();
  bool useKit = false;
  bool busy = false;
  String? error;
  int score = 0;
  int generation = 0;
  Timer? debounce;
  @override
  void dispose() {
    debounce?.cancel();
    generation++;
    for (final controller in [authorization, password, confirmation]) {
      controller.clear();
      controller.dispose();
    }
    super.dispose();
  }

  void strength(String value) {
    final request = ++generation;
    debounce?.cancel();
    final app = ref.read(openWardProvider);
    debounce = Timer(const Duration(milliseconds: 250), () async {
      try {
        final result = await app.passwordScore(password: value);
        if (mounted && generation == request) setState(() => score = result);
      } on Object {
        if (mounted && generation == request) setState(() => score = 0);
      }
    });
  }

  Future<void> change() async {
    final l = context.l10n;
    if (password.text != confirmation.text) {
      setState(() => error = l.vaultMismatch);
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await ref
          .read(openWardProvider)
          .changeVaultPassword(
            authorization: authorization.text,
            useKit: useKit,
            password: password.text,
          );
      if (mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l.vaultPasswordChanged)));
      }
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => error = !isVaultError(e, VaultErrorKind.credential)
              ? l.vaultPasswordChangeError
              : useKit
              ? l.vaultWrongKit
              : l.vaultWrongPassword,
        );
      }
    } finally {
      if (mounted) {
        authorization.clear();
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = owOf(context).colors;
    Widget field(
      TextEditingController controller,
      String label, {
      int? maxLength,
    }) => VaultSecretField(
      controller: controller,
      enabled: !busy,
      label: label,
      maxLength: maxLength,
      onChanged: controller == password ? strength : null,
    );
    return AlertDialog(
      title: Text(l.vaultChangePassword),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l.vaultChangeExplain),
              const SizedBox(height: 8),
              Text(l.vaultKeysStay, style: TextStyle(color: c.textMuted)),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l.vaultUseKit),
                value: useKit,
                onChanged: busy
                    ? null
                    : (value) => setState(() {
                        useKit = value;
                        authorization.clear();
                      }),
              ),
              const SizedBox(height: 8),
              field(
                authorization,
                useKit ? l.vaultKit : l.vaultCurrentPassword,
                maxLength: useKit ? 256 : 128,
              ),
              const SizedBox(height: 12),
              Text(
                l.vaultPasswordHint,
                style: TextStyle(fontSize: OwText.small, color: c.textMuted),
              ),
              const SizedBox(height: 8),
              field(password, l.vaultNewPassword, maxLength: 128),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: score / 4,
                semanticsLabel: l.vaultStrength,
              ),
              const SizedBox(height: 12),
              field(confirmation, l.vaultConfirmPassword, maxLength: 128),
              if (error != null) ...[
                const SizedBox(height: 12),
                Text(error!, style: TextStyle(color: c.danger)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.of(context).pop(),
          child: Text(l.vaultCancel),
        ),
        FilledButton(
          onPressed: busy ? null : change,
          child: Text(busy ? l.vaultBusy : l.vaultChangePassword),
        ),
      ],
    );
  }
}
