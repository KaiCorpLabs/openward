import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/platform.dart';
import '../core/providers.dart';
import '../core/vault_state.dart';
import '../history/history.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/security.dart';
import '../src/rust/api/vault.dart' show VaultErrorKind;
import '../settings/setting_row.dart';
import '../ui/notices.dart';
import '../ui/tokens.dart';
import '../ui/vigia.dart';
import '../ui/vigia_controls.dart';
import '../ui/vigia_dialog.dart';
import '../ui/widgets.dart';
import 'credentials.dart';
import 'backups.dart';
import 'failure.dart';
import 'new_password.dart';
import 'quarantine.dart';
import 'recovery.dart';
import 'unlock.dart';

String _formatAutoLock(AppLocalizations l, int seconds) {
  if (seconds == 0) return l.vaultNever;
  if (seconds < 60) return l.durationSec(seconds);
  if (seconds >= 3600) {
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    return minutes == 0 ? '$hours h' : l.durationHours(hours, minutes);
  }
  final minutes = seconds ~/ 60;
  final rem = seconds % 60;
  return rem == 0 ? l.durationMinutes(minutes) : l.durationMinSec(minutes, rem);
}

/// Settings › Security, with the rows of the other sections.
class VaultSettings extends ConsumerStatefulWidget {
  const VaultSettings({super.key});
  @override
  ConsumerState<VaultSettings> createState() => _VaultSettingsState();
}

class _VaultSettingsState extends ConsumerState<VaultSettings> {
  bool busy = false;
  bool linuxAck = false;
  String? error;

  /// What the core said, when `error` does not say all of it.
  Object? cause;

  Future<void> native(bool enable) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final app = ref.read(vaelikProvider);
      if (enable) {
        await app.enableNative(linuxAck: linuxAck);
      } else {
        await app.disableNative();
      }
    } on Object catch (e) {
      if (mounted) {
        final l = context.l10n;
        // The system's own refusal, or the user's when it asked.
        final system = isVaultError(e, VaultErrorKind.systemKey);
        setState(() {
          error = system
              ? l.vaultNativeError
              : l.vaultFailed(errorReason(l, e));
          cause = system ? null : e;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> open(Widget dialog) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => dialog,
    );
    // Another kit has another fingerprint, which no event tells.
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final view = ref.watch(securityProvider);
    final app = ref.read(vaelikProvider);
    final deviceOnly = app.vaultNeedsPassword();
    final legacy = view.phase == VaultPhase.legacy;
    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionLabel(l.vaultSection),
          if (legacy || deviceOnly)
            _unfinished(l, deviceOnly: deviceOnly)
          else
            ..._protected(l, view),
          const QuarantineSection(),
          const SizedBox(height: OwSpace.s4),
          _Note(l.vaultScope),
          if (!legacy) ...[
            const SizedBox(height: OwSpace.s12),
            SectionLabel(l.vaultLockSection),
            ..._locking(l, view),
            if (!deviceOnly) ...[
              const SizedBox(height: OwSpace.s12),
              SectionLabel(l.vaultNativeSection),
              ..._native(l, view, app.nativeProtection()),
            ],
            const SizedBox(height: OwSpace.s12),
            const StoredCredentials(),
          ],
          if (error case final text?) VaultFailure(text, cause: cause),
          if (!deviceOnly) ...[
            const SizedBox(height: OwSpace.s12),
            const VaultBackups(),
          ],
        ],
      ),
    );
  }

  /// What is left to do for the vault to be the user's alone.
  Widget _unfinished(AppLocalizations l, {required bool deviceOnly}) => Padding(
    padding: const EdgeInsets.only(top: OwSpace.s4),
    child: Callout(
      tone: Tone.warn,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            deviceOnly
                ? (Device.mobile
                      ? l.vaultDeviceReminderMobile
                      : l.vaultDeviceReminder)
                : l.vaultPlainStatus,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: OwSpace.s3),
          Text(
            deviceOnly
                ? (Device.mobile
                      ? l.vaultDeviceWarningMobile
                      : l.vaultDeviceWarning)
                : l.vaultLegacy,
          ),
          const SizedBox(height: OwSpace.s3),
          Text(l.vaultCloseSessions),
          const SizedBox(height: OwSpace.s6),
          FilledButton(
            key: const ValueKey('settings.vaultSetup'),
            onPressed: () => open(const VaultSetup()),
            child: Text(deviceOnly ? l.vaultFinishSetup : l.vaultEnable),
          ),
        ],
      ),
    ),
  );

  List<Widget> _protected(AppLocalizations l, SecurityView view) {
    final kit = view.recoveryAvailable
        ? ref.read(vaelikProvider).recoveryFingerprint()
        : null;
    return [
      Padding(
        padding: const EdgeInsets.symmetric(vertical: OwSpace.s5),
        child: Text(
          view.recoveryAvailable
              ? l.vaultProtectedStatus
              : l.vaultMissingKitStatus,
        ),
      ),
      SettingRow(
        label: l.vaultPassword,
        help: l.vaultPasswordHelp,
        control: OutlinedButton(
          key: const ValueKey('settings.vaultPassword'),
          onPressed: () => open(const VaultPasswordChange()),
          child: Text(l.vaultChangeAction),
        ),
      ),
      SettingRow(
        label: l.vaultKit,
        help: kit == null ? l.vaultKitPurpose : l.vaultKitHelp(kit),
        control: OutlinedButton(
          key: const ValueKey('settings.vaultKit'),
          onPressed: () => open(const VaultSetup(regenerate: true)),
          child: Text(l.vaultRegenerateAction),
        ),
      ),
    ];
  }

  List<Widget> _locking(AppLocalizations l, SecurityView view) {
    final app = ref.read(vaelikProvider);
    final now = view.autoLockSeconds.toInt();
    final choices = {0, 60, 300, 900, 1800, 3600, now}.toList()..sort();
    return [
      SettingRow(
        label: l.vaultLock,
        help: l.vaultSessions,
        control: OutlinedButton.icon(
          key: const ValueKey('settings.vaultLock'),
          onPressed: () {
            ref.read(historyProvider.notifier).flush();
            unawaited(
              runAction(context, app.lockVault, failed: (l, _) => l.keyFailed),
            );
          },
          icon: const Icon(Icons.lock_outline, size: 16),
          label: Text(l.vaultLockAction),
        ),
      ),
      SettingRow(
        label: l.vaultAutoLock,
        control: DropdownButton<int>(
          key: const ValueKey('settings.vaultAutoLock'),
          style: fieldTextStyle(context),
          value: now,
          items: [
            for (final n in choices)
              DropdownMenuItem(value: n, child: Text(_formatAutoLock(l, n))),
          ],
          onChanged: (n) {
            if (n == null) return;
            unawaited(
              runAction(
                context,
                () => app.setAutoLock(seconds: BigInt.from(n)),
              ),
            );
          },
        ),
      ),
    ];
  }

  List<Widget> _native(
    AppLocalizations l,
    SecurityView view,
    NativeProtection kind,
  ) {
    if (kind == NativeProtection.unsupported) {
      return [_Note(l.vaultNativeUnsupported)];
    }
    // The keyring of Linux may give the key without asking: it is on only
    // for who has said they know.
    final asks = kind == NativeProtection.sessionKeyring && !view.nativeEnabled;
    return [
      SettingRow(
        label: nativeLabel(l, kind),
        help: l.vaultNativeExplain,
        control: Switch(
          key: const ValueKey('settings.vaultNative'),
          value: view.nativeEnabled,
          onChanged: busy || (asks && !linuxAck) ? null : native,
        ),
      ),
      if (asks) ...[
        Text(l.vaultLinuxWarning),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: linuxAck,
          title: Text(l.vaultLinuxAccept),
          onChanged: busy ? null : (v) => setState(() => linuxAck = v ?? false),
        ),
      ],
    ];
  }
}

/// What a section says besides its settings.
class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: OwSpace.s4),
    child: Text(
      text,
      style: TextStyle(
        fontSize: OwText.small,
        height: 1.4,
        color: owOf(context).colors.textMuted,
      ),
    ),
  );
}

/// Where the setup is: a password, the kit to save, and two of its groups
/// to prove it was.
enum _Step { password, kit, confirm }

class VaultSetup extends ConsumerStatefulWidget {
  const VaultSetup({this.regenerate = false, this.firstUse = false, super.key});
  final bool firstUse;
  final bool regenerate;
  @override
  ConsumerState<VaultSetup> createState() => _VaultSetupState();
}

class _VaultSetupState extends ConsumerState<VaultSetup> {
  final password = TextEditingController();
  final confirmation = TextEditingController();
  final group3 = TextEditingController();
  final group12 = TextEditingController();
  final groupFocus = FocusNode();
  _Step step = _Step.password;
  String? kit;
  List<int>? qr;
  bool saved = false;

  /// The vault would take the password typed.
  bool enough = false;

  /// What it is doing, in words, while it is.
  String? doing;
  String? error;

  /// What the core said, when `error` does not say all of it.
  Object? cause;
  late final Future<void> Function() cancelSetup;

  bool get busy => doing != null;
  bool get ready =>
      !busy &&
      switch (step) {
        _Step.password => widget.regenerate ? password.text.isNotEmpty : enough,
        _Step.kit => saved,
        _Step.confirm =>
          group3.text.trim().isNotEmpty && group12.text.trim().isNotEmpty,
      };

  @override
  void initState() {
    super.initState();
    cancelSetup = ref.read(vaelikProvider).cancelVaultSetup;
  }

  @override
  void dispose() {
    for (final c in [password, confirmation, group3, group12]) {
      c.clear();
      c.dispose();
    }
    groupFocus.dispose();
    kit = null;
    qr = null;
    unawaited(cancelSetup());
    super.dispose();
  }

  /// Runs `task` while the dialog says `what`.
  Future<void> run(String what, Future<void> Function() task) async {
    setState(() {
      doing = what;
      error = null;
      cause = null;
    });
    try {
      await task();
    } on Object catch (e) {
      if (mounted) setState(() => fail(e));
    } finally {
      if (mounted) setState(() => doing = null);
    }
  }

  /// Says what failed, and goes back where it can go on from.
  void fail(Object e) {
    final l = context.l10n;
    if (isVaultError(e, VaultErrorKind.credential)) {
      error = l.vaultWrongPassword;
    } else if (isVaultError(e, VaultErrorKind.kitGroups)) {
      // The kit is still waiting: only they have to be typed again.
      error = l.vaultKitGroupsWrong;
      // Once the field takes the keyboard again.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) groupFocus.requestFocus();
      });
    } else if (isVaultError(e, VaultErrorKind.setupExpired)) {
      startAgain();
      error = widget.regenerate
          ? '${l.vaultSetupExpired} ${l.vaultOldKitWorks}'
          : l.vaultSetupExpired;
    } else {
      error = l.vaultFailed(errorReason(l, e));
      cause = e;
    }
  }

  /// There is no kit prepared: another needs the password again.
  void startAgain() {
    for (final c in [password, confirmation, group3, group12]) {
      c.clear();
    }
    step = _Step.password;
    kit = null;
    qr = null;
    saved = false;
    enough = false;
  }

  void advance() {
    if (!ready) return;
    final l = context.l10n;
    switch (step) {
      case _Step.password:
        if (!widget.regenerate && password.text != confirmation.text) {
          setState(() {
            error = l.vaultMismatch;
            cause = null;
          });
        } else {
          unawaited(run(l.vaultPreparingKit, prepare));
        }
      case _Step.kit:
        setState(() {
          kit = null;
          qr = null;
          error = null;
          step = _Step.confirm;
        });
      case _Step.confirm:
        unawaited(
          run(
            widget.regenerate ? l.vaultActivatingKit : l.vaultEncrypting,
            () async {
              await ref
                  .read(vaelikProvider)
                  .completeVaultSetup(
                    group3: group3.text,
                    group12: group12.text,
                  );
              if (mounted) Navigator.of(context).pop();
            },
          ),
        );
    }
  }

  Future<void> prepare() async {
    final app = ref.read(vaelikProvider);
    final text = widget.regenerate
        ? await app.prepareRecoveryKit(password: password.text)
        : await app.prepareVault(password: password.text);
    if (!mounted) return app.cancelVaultSetup();
    final modules = await app.preparedRecoveryQr();
    // Cancellation may reach a worker before prepare starts. Clear again
    // after completion so no abandoned password/kit remains prepared.
    if (!mounted) return app.cancelVaultSetup();
    password.clear();
    confirmation.clear();
    setState(() {
      kit = text;
      qr = modules;
      step = _Step.kit;
    });
  }

  Future<void> savePdf() async {
    final l = context.l10n;
    try {
      final kept = await saveRecoveryPdf(ref.read(vaelikProvider), l);
      if (!kept && mounted) setState(() => error = l.vaultPdfNotKept);
    } on Object catch (e) {
      if (isVaultError(e, VaultErrorKind.setupExpired)) rethrow;
      if (!mounted) return;
      final taken = isVaultError(e, VaultErrorKind.exists);
      setState(() {
        error = taken ? l.backupExists : l.vaultPdfError;
        cause = taken ? null : e;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final desktop = Vigia.of(context);
    final body = SingleChildScrollView(
      key: desktop ? ValueKey(step) : null,
      padding: desktop
          ? const EdgeInsets.symmetric(vertical: OwSpace.s10)
          : EdgeInsets.zero,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...switch (step) {
            _Step.password => _password(l),
            _Step.kit => _kit(l),
            _Step.confirm => _groups(l),
          },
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
        key: const ValueKey('vault.setup.next'),
        busy: busy,
        onPressed: ready ? advance : null,
        label: switch (step) {
          _Step.password =>
            desktop
                ? l.vigiaPrepareKit
                : widget.regenerate
                ? l.vaultRegenerateKit
                : l.vaultEnable,
          _Step.kit => l.vaultKitContinue,
          _Step.confirm =>
            widget.regenerate ? l.vaultConfirmReplacement : l.vaultConfirmKit,
        },
        busyLabel: doing,
      ),
    ];
    if (desktop) {
      return VigiaDialog(
        icon: Glyph.shieldCheck,
        title: switch (step) {
          _Step.password =>
            widget.regenerate ? l.vaultCurrentPassword : l.vaultPassword,
          _Step.kit => l.vaultKit,
          _Step.confirm => l.vigiaCheckKit,
        },
        trailing: Semantics(
          liveRegion: true,
          child: Text(
            l.jobProgress('${step.index + 1}', '${_Step.values.length}'),
            key: const ValueKey('vigia.security.progress'),
            style: TextStyle(
              color: context.ow.colors.textMuted,
              fontSize: OwText.body,
            ),
          ),
        ),
        width: 584,
        height: 586,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LinearProgressIndicator(
              value: (step.index + 1) / _Step.values.length,
            ),
            Expanded(child: body),
          ],
        ),
        actions: actions,
        showClose: false,
      );
    }
    return AlertDialog(
      title: Text(widget.regenerate ? l.vaultRegenerateKit : l.vaultEnable),
      content: SizedBox(width: 520, child: body),
      actions: actions,
    );
  }

  List<Widget> _password(AppLocalizations l) => [
    if (widget.regenerate) ...[
      Text(l.vaultRotateWarning),
      const SizedBox(height: 8),
      Text(
        l.vaultKeysStay,
        style: TextStyle(color: owOf(context).colors.textMuted),
      ),
    ] else
      Text(
        Vigia.of(context) ? l.vigiaVaultCompatibility : l.vaultCompatibility,
      ),
    const SizedBox(height: 12),
    Text(Vigia.of(context) ? l.vigiaVaultScope : l.vaultScope),
    if (!widget.regenerate && !widget.firstUse) ...[
      const SizedBox(height: 8),
      Text(l.vaultCloseSessions),
    ],
    const SizedBox(height: 16),
    if (widget.regenerate)
      VaultSecretField(
        fieldKey: const ValueKey('vault.authorization'),
        controller: password,
        enabled: !busy,
        maxLength: 4096,
        counterText: '',
        label: l.vaultCurrentPassword,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => advance(),
      )
    else
      NewPasswordFields(
        label: l.vaultPassword,
        password: password,
        confirmation: confirmation,
        enabled: !busy,
        onEnough: (v) => setState(() => enough = v),
        onSubmitted: advance,
      ),
  ];

  List<Widget> _kit(AppLocalizations l) => [
    Text(l.vaultKitWarning),
    const SizedBox(height: 8),
    Text(l.vaultKitCopies),
    const SizedBox(height: 16),
    Text(
      kit ?? '',
      key: const ValueKey('vault.kitText'),
      style: const TextStyle(fontFamily: 'monospace', height: 1.8),
    ),
    if (qr case final modules?) ...[
      const SizedBox(height: 16),
      RecoveryQr(modules: modules),
    ],
    const SizedBox(height: 16),
    OutlinedButton.icon(
      onPressed: busy ? null : () => run(l.vaultWorking, savePdf),
      icon: const Icon(Icons.picture_as_pdf_outlined),
      label: Text(l.vaultSavePdf),
    ),
    const SizedBox(height: 8),
    CheckboxListTile(
      key: const ValueKey('vault.kitSaved'),
      contentPadding: EdgeInsets.zero,
      value: saved,
      onChanged: busy ? null : (v) => setState(() => saved = v ?? false),
      title: Text(l.vaultSaved),
    ),
  ];

  List<Widget> _groups(AppLocalizations l) => [
    if (Vigia.of(context)) ...[
      Text(l.vigiaCheckKitHint),
      const SizedBox(height: OwSpace.s10),
    ],
    VaultSecretField(
      fieldKey: const ValueKey('vault.group3'),
      controller: group3,
      focusNode: groupFocus,
      autofocus: true,
      enabled: !busy,
      maxLength: 4,
      counterText: '',
      label: l.vaultGroup3,
      onChanged: (_) => setState(() {}),
    ),
    const SizedBox(height: 12),
    VaultSecretField(
      fieldKey: const ValueKey('vault.group12'),
      controller: group12,
      enabled: !busy,
      maxLength: 4,
      counterText: '',
      label: l.vaultGroup12,
      onChanged: (_) => setState(() {}),
      onSubmitted: (_) => advance(),
    ),
  ];
}
