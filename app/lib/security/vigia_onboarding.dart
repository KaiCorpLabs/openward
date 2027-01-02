part of 'onboarding.dart';

enum _Protection { password, device, plaintext }

extension on _VaultOnboardingState {
  Widget _vigia(
    BuildContext context,
    Vaelik app, {
    required bool topBar,
    required bool pending,
    required bool linux,
  }) {
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    Future<void> start() async {
      if (pending) return;
      switch (selection) {
        case _Protection.password:
          await showDialog<void>(
            context: context,
            barrierDismissible: false,
            builder: (_) => const VaultSetup(firstUse: true),
          );
        case _Protection.device:
          if (linux && !acknowledged) return;
          await choose(
            _Way.device,
            () => app.deferVaultSetup(linuxAck: acknowledged),
          );
        case _Protection.plaintext:
          final agreed = await confirmAction(
            context,
            title: l.vigiaPlainConfirm,
            body: l.vigiaPlainWarning,
            action: l.vaultContinuePlaintext,
            danger: true,
            icon: Icons.lock_open,
            actionKey: const ValueKey('vigia.confirmPlain'),
          );
          if (agreed && context.mounted && selection == _Protection.plaintext) {
            await choose(_Way.plaintext, app.continueWithoutEncryption);
          }
      }
    }

    Widget choice(_Protection value, Glyph icon, String title, String detail) {
      final picked = selection == value;
      final unsafe = value == _Protection.plaintext;
      final tone = unsafe ? c.warn : c.accentText;
      final selectedColor = unsafe ? c.warnSoft : c.accentSoft;
      return VigiaTile(
        key: ValueKey('vigia.protection.${value.name}'),
        selected: picked,
        onTap: pending ? null : () => selectProtection(value),
        color: picked ? selectedColor : c.raised,
        border: picked ? (unsafe ? c.warn : c.accent) : c.outline,
        radius: ow.shape.radiusLarge,
        padding: const EdgeInsets.all(OwSpace.s8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: OwSpace.s1),
              child: VigiaIcon(
                icon,
                color: picked || unsafe ? tone : c.textMuted,
                size: OwSpace.s10,
              ),
            ),
            const SizedBox(width: OwSpace.s6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (value == _Protection.password) ...[
                    Text(
                      l.vaultRecommended,
                      style: TextStyle(
                        color: c.accentText,
                        fontSize: OwText.small,
                        fontWeight: OwWeight.medium,
                      ),
                    ),
                    const SizedBox(height: OwSpace.s2),
                  ],
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: OwText.label,
                      color: c.text,
                      fontWeight: OwWeight.strong,
                    ),
                  ),
                  const SizedBox(height: OwSpace.s2),
                  Text(
                    detail,
                    style: TextStyle(
                      fontSize: OwText.body,
                      height: 1.4,
                      color: picked ? c.text : c.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: OwSpace.s4),
            if (picked)
              VigiaIcon(Glyph.circleCheck, color: tone)
            else
              Container(
                width: OwIcon.large,
                height: OwIcon.large,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: c.control),
                ),
              ),
          ],
        ),
      );
    }

    final requiresAck = selection == _Protection.device && linux;
    final (key, action) = switch (selection) {
      _Protection.password => ('setup', l.vigiaSetupVault),
      _Protection.device => (
        'later',
        busy == _Way.device ? l.vaultEncrypting : l.vaultLater,
      ),
      _Protection.plaintext => (
        'plaintext',
        busy == _Way.plaintext ? l.vaultWorking : l.vaultContinuePlaintext,
      ),
    };
    return VigiaEntry(
      topBar: topBar,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          VigiaHeading(l.vigiaOnboardTitle),
          const SizedBox(height: OwSpace.s4),
          Text(
            l.vigiaOnboardIntro,
            style: TextStyle(
              color: c.textMuted,
              fontSize: OwText.lead,
              height: 1.45,
            ),
          ),
          const SizedBox(height: OwSpace.s10),
          choice(
            _Protection.password,
            Glyph.shieldCheck,
            l.vaultOptionPassword,
            l.vaultOptionPasswordBody,
          ),
          const SizedBox(height: OwSpace.s5),
          choice(
            _Protection.device,
            Glyph.laptop,
            l.vaultOptionDevice,
            l.vaultOptionDeviceBody,
          ),
          if (requiresAck) ...[
            const SizedBox(height: OwSpace.s6),
            Text(l.vaultLinuxWarning, style: TextStyle(color: c.textMuted)),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: acknowledged,
              title: Text(l.vaultLinuxAccept),
              onChanged: pending ? null : acknowledgeLinux,
            ),
          ],
          const SizedBox(height: OwSpace.s5),
          choice(
            _Protection.plaintext,
            Glyph.lockKeyholeOpen,
            l.vaultPlainStatus,
            l.vaultOptionPlainBody,
          ),
          if (error case final text?) VaultFailure(text, cause: cause),
          const SizedBox(height: OwSpace.s10),
          VigiaButton(
            action,
            tone: selection == _Protection.plaintext
                ? VigiaTone.outline
                : VigiaTone.primary,
            key: ValueKey('vault.onboarding.$key'),
            wrap: true,
            after: Glyph.arrowRight,
            onPressed: pending || (requiresAck && !acknowledged) ? null : start,
          ),
          const SizedBox(height: OwSpace.s4),
          VigiaButton(
            l.restoreCopy,
            key: const ValueKey('vault.onboarding.restore'),
            wrap: true,
            tone: VigiaTone.link,
            icon: Glyph.archive,
            onPressed: pending ? null : () => restoreCopy(context, ref),
          ),
          Text(
            l.restoreCopySetup,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: c.textSubtle,
              fontSize: OwText.small,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }
}
