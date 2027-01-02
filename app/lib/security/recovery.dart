import 'dart:math';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/providers.dart';
import '../core/save_file.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/app.dart';
import '../src/rust/api/vault.dart' show VaultErrorKind;
import '../ui/notices.dart';
import '../ui/tokens.dart';
import '../ui/vigia.dart';
import '../ui/vigia_controls.dart';
import '../ui/vigia_dialog.dart';
import '../ui/widgets.dart';
import 'failure.dart';
import 'new_password.dart';
import 'unlock.dart';

/// False when it was written and went nowhere: a phone's sheet was closed.
Future<bool> saveRecoveryPdf(Vaelik app, AppLocalizations l) async {
  final location = await chooseSave(
    datedName('vaelik-recovery-kit', 'pdf'),
    types: const [
      XTypeGroup(label: 'PDF', extensions: ['pdf']),
    ],
  );
  if (location == null) return true;
  try {
    await app.exportPreparedRecovery(
      path: location.path,
      spanish: l.localeName.startsWith('es'),
      // Today where the user is, not in UTC.
      date: DateTime.now().toIso8601String().split('T').first,
    );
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

  /// The vault would take the new one.
  bool enough = false;
  String? error;

  /// What the core said, when `error` does not say all of it.
  Object? cause;
  @override
  void dispose() {
    for (final controller in [authorization, password, confirmation]) {
      controller.clear();
      controller.dispose();
    }
    super.dispose();
  }

  bool get ready => !busy && enough && authorization.text.isNotEmpty;

  Future<void> change() async {
    if (!ready) return;
    final l = context.l10n;
    if (password.text != confirmation.text) {
      setState(() {
        error = l.vaultMismatch;
        cause = null;
      });
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await ref
          .read(vaelikProvider)
          .changeVaultPassword(
            authorization: authorization.text,
            useKit: useKit,
            password: password.text,
          );
      if (mounted) {
        Navigator.of(context).pop();
        showAnswerNotice(ScaffoldMessenger.of(context), l.vaultPasswordChanged);
      }
    } on Object catch (e) {
      if (mounted) {
        final wrong = isVaultError(e, VaultErrorKind.credential);
        setState(() {
          error = !wrong
              ? l.vaultFailed(errorReason(l, e))
              : useKit
              ? l.vaultWrongKit
              : l.vaultWrongPassword;
          cause = wrong ? null : e;
        });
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
    final desktop = Vigia.of(context);
    final body = SingleChildScrollView(
      padding: desktop
          ? const EdgeInsets.symmetric(vertical: OwSpace.s10)
          : EdgeInsets.zero,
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
          VaultSecretField(
            fieldKey: const ValueKey('vault.authorization'),
            controller: authorization,
            enabled: !busy,
            label: useKit ? l.vaultKit : l.vaultCurrentPassword,
            maxLength: useKit ? 256 : 4096,
            counterText: '',
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: OwSpace.s6),
          NewPasswordFields(
            label: l.vaultNewPassword,
            password: password,
            confirmation: confirmation,
            enabled: !busy,
            onEnough: (v) => setState(() => enough = v),
            onSubmitted: change,
          ),
          if (error case final text?) VaultFailure(text, cause: cause),
        ],
      ),
    );
    final actions = <Widget>[
      TextButton(
        onPressed: busy ? null : () => Navigator.of(context).pop(),
        child: Text(l.vaultCancel),
      ),
      OwBusyButton(
        busy: busy,
        onPressed: ready ? change : null,
        label: l.vaultChangePassword,
        busyLabel: l.vaultChangingPassword,
      ),
    ];
    if (desktop) {
      return VigiaDialog(
        icon: Glyph.lockKeyhole,
        title: l.vaultChangePassword,
        width: 544,
        body: body,
        actions: actions,
        showClose: false,
      );
    }
    return AlertDialog(
      title: Text(l.vaultChangePassword),
      content: SizedBox(width: 480, child: body),
      actions: actions,
    );
  }
}
