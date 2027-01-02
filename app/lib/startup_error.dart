import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app.dart';
import 'core/errors.dart';
import 'core/platform.dart';
import 'core/settings.dart';
import 'l10n/l10n.dart';
import 'src/rust/api/vault.dart' show VaultErrorKind;
import 'ui/tokens.dart';
import 'ui/vigia.dart';
import 'window/vigia_entry.dart';
import 'ui/widgets.dart';
import 'window/chrome.dart';

/// The window when Vaelik cannot open its data: a vault written by a
/// newer version (after going back to an older beta), a folder without
/// permission, a damaged file. Nothing is touched; the user can look at the
/// folder or quit.
class StartupErrorApp extends StatelessWidget {
  const StartupErrorApp({
    super.key,
    required this.error,
    required this.dataDir,
    this.settings = const Settings(),
  });

  /// What opening threw: its kind picks the words, its text goes to
  /// «Detalles».
  final Object error;

  /// Null when the folder itself could not be found.
  final String? dataDir;
  final Settings settings;

  @override
  Widget build(BuildContext context) {
    final desktop = Vigia.of(context);
    final preferences = desktop ? settings : const Settings();
    final themes = themesFor(preferences, vigia: desktop);
    return MaterialApp(
      title: 'Vaelik',
      debugShowCheckedModeBanner: false,
      themeMode: themeModeFor(preferences.theme),
      theme: themes.light,
      darkTheme: themes.dark,
      highContrastTheme: preferences.systemContrast
          ? themes.contrastLight
          : null,
      highContrastDarkTheme: preferences.systemContrast
          ? themes.contrastDark
          : null,
      localizationsDelegates: interfaceLocalizations,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: localeFor(preferences.language),
      localeListResolutionCallback: supportedLocale,
      builder: desktop
          ? (context, child) => MediaQuery(
              data: interfaceMedia(
                MediaQuery.of(context),
                motion: preferences.motion,
                textScale: preferences.textScale,
              ),
              child: child!,
            )
          : null,
      home: _StartupError(error: error, dataDir: dataDir),
    );
  }
}

class _StartupError extends StatelessWidget {
  const _StartupError({required this.error, required this.dataDir});

  final Object error;
  final String? dataDir;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final ow = context.ow;
    final theme = Theme.of(context);
    final dir = dataDir;
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.error_outline, size: OwSpace.s16, color: ow.colors.warn),
        const SizedBox(height: OwSpace.s6),
        Text(l.startupErrorTitle, style: theme.textTheme.titleLarge),
        const SizedBox(height: OwSpace.s6),
        Text(
          dir == null
              ? l.startupNoFolderBody
              : isVaultError(error, VaultErrorKind.newerFormat)
              ? l.startupNewerBody(dir)
              : isVaultError(error, VaultErrorKind.beforeRename)
              ? l.startupBeforeRenameBody(dir)
              : isVaultError(error, VaultErrorKind.openElsewhere)
              ? l.startupElsewhereBody(dir)
              : l.startupErrorBody(dir),
          style: const TextStyle(height: 1.45),
        ),
        const SizedBox(height: OwSpace.s8),
        Text(
          l.startupErrorDetails,
          style: TextStyle(fontSize: OwText.small, color: ow.colors.textMuted),
        ),
        const SizedBox(height: OwSpace.s2),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(OwSpace.s5),
          decoration: BoxDecoration(
            color: ow.colors.sunken,
            borderRadius: BorderRadius.circular(ow.shape.radius),
          ),
          child: SelectableText(errorDetails(error), style: monoStyle(context)),
        ),
        const SizedBox(height: OwSpace.s10),
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.end,
            runSpacing: OwSpace.s4,
            spacing: OwSpace.s4,
            children: [
              OutlinedButton(
                onPressed: () => exit(1),
                child: Text(l.startupQuit),
              ),
              // A phone's data folder is private to the app.
              if (dir != null && Device.runsPrograms)
                FilledButton(
                  autofocus: true,
                  onPressed: () => launchUrl(Uri.directory(dir)),
                  child: Text(l.startupShowFolder),
                ),
            ],
          ),
        ),
      ],
    );
    return Scaffold(
      body: Vigia.of(context)
          ? VigiaEntry(pose: null, topBar: customTitleBar, body: body)
          : Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(OwSpace.s16),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: body,
                ),
              ),
            ),
    );
  }
}
