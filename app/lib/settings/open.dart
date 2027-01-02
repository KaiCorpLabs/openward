// Opening Ajustes, and the section it shows.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../tabs/tabs.dart';

enum SettingsSection { general, appearance, terminal, logs, security }

class SettingsSectionNotifier extends Notifier<SettingsSection> {
  @override
  SettingsSection build() => SettingsSection.general;

  void show(SettingsSection section) => state = section;
}

/// The section Ajustes shows: the last one chosen, or the one asked for.
final settingsSectionProvider =
    NotifierProvider<SettingsSectionNotifier, SettingsSection>(
      SettingsSectionNotifier.new,
    );

/// Opens Ajustes, at `section` if one is given.
void openSettings(WidgetRef ref, [SettingsSection? section]) {
  if (section != null) {
    ref.read(settingsSectionProvider.notifier).show(section);
  }
  ref.read(tabsProvider.notifier).openPage(PageKind.settings);
}
