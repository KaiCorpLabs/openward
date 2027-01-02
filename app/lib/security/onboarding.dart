import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../src/rust/api/app.dart' show Vaelik;
import '../core/platform.dart';
import '../core/providers.dart';
import '../core/vault_state.dart';
import '../l10n/l10n.dart';
import '../ui/tokens.dart';
import '../ui/confirm.dart';
import '../ui/vigia.dart';
import '../ui/vigia_controls.dart';
import '../window/vigia_entry.dart';
import '../ui/vaelik_mark.dart';
import '../window/chrome.dart';
import '../src/rust/api/security.dart';
import '../src/rust/api/vault.dart' show VaultErrorKind;
import 'backups.dart';
import 'failure.dart';
import 'settings.dart';
import 'unlock.dart';

part 'vigia_onboarding.dart';

class VaultOnboarding extends ConsumerStatefulWidget {
  const VaultOnboarding({super.key});
  @override
  ConsumerState<VaultOnboarding> createState() => _VaultOnboardingState();
}

class _VaultOnboardingState extends ConsumerState<VaultOnboarding> {
  /// What was chosen, while it is done.
  _Way? busy;
  _Protection selection = _Protection.password;

  void selectProtection(_Protection value) {
    setState(() {
      selection = value;
      error = null;
      cause = null;
    });
  }

  void acknowledgeLinux(bool? value) =>
      setState(() => acknowledged = value ?? false);
  bool acknowledged = false;
  String? error;

  /// What the core said, when `error` does not say all of it.
  Object? cause;

  Future<void> choose(_Way way, Future<void> Function() apply) async {
    setState(() {
      busy = way;
      error = null;
    });
    try {
      await apply();
    } on Object catch (e) {
      if (mounted) {
        final l = context.l10n;
        final key = isVaultError(e, VaultErrorKind.systemKey);
        setState(() {
          error = key ? l.vaultDeviceError : l.vaultFailed(errorReason(l, e));
          cause = key ? null : e;
        });
      }
    } finally {
      if (mounted) setState(() => busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = owOf(context).colors;
    final view = ref.watch(securityProvider);
    final pending = busy != null || view.phase == VaultPhase.changing;
    final app = ref.read(vaelikProvider);
    final linux = app.nativeProtection() == NativeProtection.sessionKeyring;
    final topBar = customTitleBar && !ref.watch(fullScreenProvider);
    if (Vigia.of(context) && view.phase != VaultPhase.legacyPaused) {
      return _vigia(
        context,
        app,
        topBar: topBar,
        linux: linux,
        pending: pending,
      );
    }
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
                        width: 520,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: VaelikMark(size: 56),
                            ),
                            const SizedBox(height: 16),
                            Semantics(
                              header: true,
                              child: Text(
                                l.vaultOnboardingTitle,
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineSmall,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Text(l.vaultOnboardingBody),
                            const SizedBox(height: 24),
                            if (view.phase == VaultPhase.legacyPaused)
                              FilledButton(
                                onPressed: pending
                                    ? null
                                    : () => ref
                                          .read(vaelikProvider)
                                          .resumeLegacyVault(),
                                child: Text(l.vaultResume),
                              )
                            else ...[
                              _Option(
                                title: l.vaultOptionPassword,
                                body: l.vaultOptionPasswordBody,
                                recommended: true,
                                button: FilledButton(
                                  key: const ValueKey('vault.onboarding.setup'),
                                  onPressed: pending
                                      ? null
                                      : () => showDialog<void>(
                                          context: context,
                                          barrierDismissible: false,
                                          builder: (_) => const VaultSetup(),
                                        ),
                                  child: Text(l.vaultEnable),
                                ),
                              ),
                              const SizedBox(height: OwSpace.s6),
                              _Option(
                                title: Device.mobile
                                    ? l.vaultOptionDeviceMobile
                                    : l.vaultOptionDevice,
                                body: Device.mobile
                                    ? l.vaultOptionDeviceBodyMobile
                                    : l.vaultOptionDeviceBody,
                                extra: linux
                                    ? [
                                        Text(
                                          l.vaultLinuxWarning,
                                          style: TextStyle(color: c.textMuted),
                                        ),
                                        CheckboxListTile(
                                          contentPadding: EdgeInsets.zero,
                                          value: acknowledged,
                                          title: Text(l.vaultLinuxAccept),
                                          onChanged: pending
                                              ? null
                                              : (v) => setState(
                                                  () =>
                                                      acknowledged = v ?? false,
                                                ),
                                        ),
                                      ]
                                    : const [],
                                button: OutlinedButton(
                                  key: const ValueKey('vault.onboarding.later'),
                                  onPressed: pending || (linux && !acknowledged)
                                      ? null
                                      : () => choose(
                                          _Way.device,
                                          () => app.deferVaultSetup(
                                            linuxAck: acknowledged,
                                          ),
                                        ),
                                  child: Text(
                                    busy == _Way.device
                                        ? l.vaultEncrypting
                                        : l.vaultLater,
                                  ),
                                ),
                              ),
                              const SizedBox(height: OwSpace.s6),
                              _Option(
                                title: l.vaultPlainStatus,
                                body: l.vaultOptionPlainBody,
                                button: OutlinedButton(
                                  key: const ValueKey(
                                    'vault.onboarding.plaintext',
                                  ),
                                  onPressed: pending
                                      ? null
                                      : () => choose(
                                          _Way.plaintext,
                                          app.continueWithoutEncryption,
                                        ),
                                  child: Text(
                                    busy == _Way.plaintext
                                        ? l.vaultWorking
                                        : l.vaultContinuePlaintext,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 24),
                              TextButton(
                                key: const ValueKey('vault.onboarding.restore'),
                                onPressed: pending
                                    ? null
                                    : () => restoreCopy(context, ref),
                                child: Text(l.restoreCopy),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                l.restoreCopySetup,
                                style: TextStyle(
                                  fontSize: OwText.small,
                                  color: c.textMuted,
                                ),
                              ),
                            ],
                            if (error case final text?)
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

/// The ways to go on that this screen starts by itself.
enum _Way { device, plaintext }

/// One way to keep the vault: what it is, what follows from it, and the
/// button that takes it. All of a kind, for them to be compared.
class _Option extends StatelessWidget {
  const _Option({
    required this.title,
    required this.body,
    required this.button,
    this.extra = const [],
    this.recommended = false,
  });

  final String title;
  final String body;
  final Widget button;

  /// What has to be known before the button is there to press.
  final List<Widget> extra;
  final bool recommended;

  @override
  Widget build(BuildContext context) {
    final ow = owOf(context);
    final c = ow.colors;
    return Container(
      padding: const EdgeInsets.all(OwSpace.s7),
      decoration: BoxDecoration(
        color: recommended ? c.accentSoft : null,
        border: Border.all(color: recommended ? c.accent : c.border),
        borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
      ),
      // The checkbox paints on it, not on what is under the box.
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: OwSpace.s4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (recommended)
                  Text(
                    context.l10n.vaultRecommended,
                    style: TextStyle(
                      fontSize: OwText.small,
                      color: c.accentText,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: OwSpace.s2),
            Text(body, style: TextStyle(color: c.textMuted)),
            ...extra,
            const SizedBox(height: OwSpace.s5),
            Align(alignment: AlignmentDirectional.centerStart, child: button),
          ],
        ),
      ),
    );
  }
}

/// Persists until password + confirmed recovery kit commit successfully.
class VaultReminder extends ConsumerWidget {
  const VaultReminder({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = owOf(context).colors;
    final buttons = customTitleBar && !ref.watch(fullScreenProvider);
    // Its color goes on under a phone's status bar; its words below it.
    return Material(
      color: c.warnSoft,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.warnLine)),
        ),
        child: WindowDragArea(
          child: SafeArea(
            bottom: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: buttons ? topBarHeight : 0,
              ),
              child: Row(
                children: [
                  if (buttons)
                    const SizedBox(
                      width: windowButtonsWidth,
                      height: topBarHeight,
                    ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: OwSpace.s4,
                        vertical: OwSpace.s2,
                      ),
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ExcludeSemantics(
                                child: Icon(
                                  Icons.warning_amber_rounded,
                                  size: 16,
                                  color: c.warn,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  Device.mobile
                                      ? l.vaultDeviceReminderMobile
                                      : l.vaultDeviceReminder,
                                  style: TextStyle(color: c.text),
                                ),
                              ),
                            ],
                          ),
                          TextButton(
                            style: TextButton.styleFrom(
                              foregroundColor: c.text,
                            ),
                            onPressed: () => showDialog<void>(
                              context: context,
                              barrierDismissible: false,
                              builder: (_) => const VaultSetup(),
                            ),
                            child: Text(l.vaultFinishSetup),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
