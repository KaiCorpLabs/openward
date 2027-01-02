part of 'settings_page.dart';

class _VigiaSettings extends ConsumerWidget {
  const _VigiaSettings(this.section);
  final SettingsSection section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final scaler = MediaQuery.textScalerOf(context);
    final canLock = ref.watch(
      securityProvider.select(
        (s) => s.phase == VaultPhase.unlocked || s.phase == VaultPhase.changing,
      ),
    );
    void lock() {
      ref.read(historyProvider.notifier).flush();
      unawaited(ref.read(securityProvider.notifier).lock());
    }

    void select(SettingsSection item) =>
        ref.read(settingsSectionProvider.notifier).show(item);
    (Glyph, String) option(SettingsSection item) => switch (item) {
      SettingsSection.general => (Glyph.settings2, l.settingsGeneral),
      SettingsSection.appearance => (Glyph.image, l.settingsAppearance),
      SettingsSection.terminal => (Glyph.squareTerminal, l.settingsTerminal),
      SettingsSection.logs => (Glyph.history, l.settingsLogs),
      SettingsSection.security => (Glyph.shieldCheck, l.vaultSecurity),
    };
    final account = Vigia.accountOf(context);
    Future<void> accountDialog() async {
      if (account != null) {
        await showDialog<void>(context: context, builder: account);
      }
    }

    Future<void> about() async {
      await showDialog<void>(
        context: context,
        builder: (context) => VigiaDialog(
          title: '${l.about} Vaelik',
          icon: Glyph.info,
          body: const SingleChildScrollView(
            padding: EdgeInsets.symmetric(vertical: OwSpace.s10),
            child: _About(),
          ),
          actions: [
            VigiaButton(l.close, onPressed: Navigator.of(context).maybePop),
          ],
        ),
      );
    }

    Widget link(
      Glyph icon,
      String name,
      VoidCallback action, {
      SettingsSection? item,
      String? id,
    }) {
      final selected = item == section;
      final ink = selected ? c.accentText : c.textMuted;
      return VigiaTile(
        key: ValueKey(
          id ??
              (item != null
                  ? 'settings.section.${item.name}'
                  : 'settings.about'),
        ),
        onTap: action,
        selected: selected,
        padding: const EdgeInsets.symmetric(
          horizontal: OwSpace.s6,
          vertical: OwSpace.s6,
        ),
        child: Row(
          children: [
            VigiaIcon(icon, color: ink),
            const SizedBox(width: OwSpace.s6),
            Expanded(
              child: Text(
                name,
                style: TextStyle(
                  color: ink,
                  fontSize: OwText.lead,
                  fontWeight: selected ? OwWeight.strong : OwWeight.medium,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return ColoredBox(
      color: c.surface,
      child: LayoutBuilder(
        builder: (context, box) {
          final pad = vigiaPagePadding(box.maxWidth);
          final wide =
              box.maxWidth >= scaler.scale(840) && box.maxHeight >= 400;
          final compact = box.maxWidth < scaler.scale(600);
          final (icon, name) = option(section);
          final content = SingleChildScrollView(
            key: PageStorageKey('settings.body.${section.name}'),
            padding: EdgeInsets.only(bottom: pad.bottom),
            child: Align(
              alignment: Alignment.topLeft,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: section == SettingsSection.appearance ? 1200 : 840,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (wide) ...[
                      VigiaHeading(name, section: true),
                      const SizedBox(height: OwSpace.s8),
                    ],
                    switch (section) {
                      SettingsSection.general => const _General(),
                      SettingsSection.appearance => const AppearanceSection(),
                      SettingsSection.terminal => const _Terminal(),
                      SettingsSection.logs => const _Logs(),
                      SettingsSection.security => const VaultSettings(),
                    },
                  ],
                ),
              ),
            ),
          );
          return Padding(
            padding: EdgeInsets.fromLTRB(pad.left, pad.top, pad.right, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (wide)
                      Expanded(child: VigiaHeading(l.settings))
                    else ...[
                      Flexible(
                        child: VigiaMenu<SettingsSection>(
                          key: const ValueKey('vigia.sections'),
                          tooltip: l.settings,
                          icon: icon,
                          label: name,
                          items: (context) => [
                            for (final s in SettingsSection.values)
                              PopupMenuItem(
                                value: s,
                                key: ValueKey('settings.section.${s.name}'),
                                child: Row(
                                  children: [
                                    VigiaIcon(
                                      option(s).$1,
                                      color: s == section
                                          ? c.accentText
                                          : c.textMuted,
                                    ),
                                    const SizedBox(width: OwSpace.s5),
                                    Expanded(child: Text(option(s).$2)),
                                    if (s == section)
                                      VigiaIcon(
                                        Glyph.check,
                                        color: c.accentText,
                                      ),
                                  ],
                                ),
                              ),
                          ],
                          onSelected: select,
                        ),
                      ),
                      const SizedBox(width: OwSpace.s4),
                      if (account != null)
                        VigiaAction(
                          Glyph.cloud,
                          l.vigiaAccountPreview,
                          key: const ValueKey('settings.account'),
                          onPressed: accountDialog,
                        ),
                      VigiaAction(
                        Glyph.info,
                        '${l.about} Vaelik',
                        key: const ValueKey('settings.about'),
                        onPressed: about,
                      ),
                    ],
                    if (canLock && compact)
                      VigiaAction(
                        Glyph.lockKeyhole,
                        l.vaultLock,
                        onPressed: lock,
                      )
                    else if (canLock)
                      VigiaButton(
                        l.vaultLock,
                        icon: Glyph.lockKeyhole,
                        onPressed: lock,
                      ),
                  ],
                ),
                SizedBox(height: wide ? OwSpace.s12 : OwSpace.s7),
                Expanded(
                  child: wide
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: scaler.scale(218),
                              child: SingleChildScrollView(
                                primary: false,
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    for (final s in SettingsSection.values) ...[
                                      link(
                                        option(s).$1,
                                        option(s).$2,
                                        () => select(s),
                                        item: s,
                                      ),
                                      const SizedBox(height: OwSpace.s1),
                                    ],
                                    Divider(
                                      color: c.border,
                                      height: OwSpace.s12,
                                    ),
                                    if (account != null)
                                      link(
                                        Glyph.cloud,
                                        l.vigiaAccountPreview,
                                        accountDialog,
                                        id: 'settings.account',
                                      ),
                                    link(
                                      Glyph.info,
                                      '${l.about} Vaelik',
                                      about,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: OwSpace.s16),
                            Expanded(child: content),
                          ],
                        )
                      : content,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
