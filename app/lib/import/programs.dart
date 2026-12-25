import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/providers.dart';
import '../keys/keys.dart';
import '../l10n/l10n.dart';
import '../security/state.dart';
import '../snippets/snippets.dart';
import '../src/rust/api/programs.dart';
import '../tunnels/tunnels.dart';
import 'program_preview.dart';
import 'program_report.dart';
import 'termius_consent.dart';

String programName(ProgramKind p) => switch (p) {
  ProgramKind.termius => 'Termius',
  ProgramKind.putty => 'PuTTY',
  ProgramKind.kitty => 'KiTTY',
  ProgramKind.mobaXterm => 'MobaXterm',
  ProgramKind.tabby => 'Tabby',
  ProgramKind.secureCrt => 'SecureCRT',
  ProgramKind.csv => 'CSV',
};

/// Reads another program's file or folder (Termius's data after saying what
/// will happen, however it got here), shows what it has, and imports what
/// the user picks.
Future<void> importFromProgram(
  BuildContext context,
  ProviderContainer container, {
  required String path,
  ProgramKind? program,
}) async {
  // The window's navigator: the page that started this (the first-run
  // guide, say) may be gone by the end.
  context = Navigator.of(context, rootNavigator: true).context;
  if (program == ProgramKind.termius && !await confirmTermius(context)) {
    return;
  }
  if (!context.mounted) return;
  var read = await _read(context, container, path, program);
  if (read?.$1.failure?.kind == ReadFailureKind.termiusUnconfirmed) {
    // Dropped or picked by hand, and it is Termius's: nothing was read.
    if (!context.mounted || !await confirmTermius(context)) return;
    if (!context.mounted) return;
    read = await _read(context, container, path, ProgramKind.termius);
  }
  if (read == null) return;
  final (ProgramRead(:data, :failure), preview) = read;
  if (!context.mounted) return data?.dispose();
  if (data == null || preview == null) {
    await showReadFailure(context, failure!);
    return;
  }
  final app = container.read(openWardProvider);
  ProgramReport? report;
  var groupName = '';
  // What it read (keys and passphrases too) goes once this is done,
  // imported or not, instead of waiting for the collector.
  try {
    Future<void>? running;
    Future<void> bring(ProgramChoice choice) async {
      report = await app.importProgramSelection(data: data, choice: choice);
      groupName = choice.groupName;
    }

    // The preview stays open until something comes in: one that fails can
    // be tried again without that item, and without reading it all again.
    await showProgramPreview(
      context,
      preview,
      onImport: (choice) => running = bring(choice),
    );
    // Closed halfway, the import still ends.
    try {
      await running;
    } catch (_) {
      // The preview said it.
    }
  } finally {
    data.dispose();
  }
  final done = report;
  if (done == null) return;
  container.read(libraryProvider.notifier).refresh();
  container.read(snippetsProvider.notifier).refresh();
  container.read(tunnelBoardProvider).refresh();
  final users = await _usersOf(container, done.savedKeys);
  if (!context.mounted) return;
  await showProgramReport(context, preview, done, groupName, keyUsers: users);
}

/// Who uses each of the keys just saved, by its path: also what was here
/// before and had none. They are read again for it: the vault told of its
/// change before these files were in their place, so whoever read the keys
/// then has not seen them.
Future<Map<String, List<String>>> _usersOf(
  ProviderContainer container,
  List<String> saved,
) async {
  if (saved.isEmpty || !vaultOpen(container.read(openWardProvider))) {
    return const {};
  }
  if (container.read(keysProvider.exists)) {
    container.read(keysProvider.notifier).refresh();
  }
  try {
    return {
      for (final k in await container.read(keysProvider.future))
        if (saved.contains(k.path)) k.path: k.usedBy,
    };
  } catch (_) {
    // The report does without: the keys' page says what is wrong.
    return const {};
  }
}

/// What there is at `path`, and what importing it would bring, worked out
/// behind a dialog that says so; Termius's data only when `program` says
/// that it is, which is after asking. Null if it failed and that has been
/// told.
Future<(ProgramRead, ProgramPreview?)?> _read(
  BuildContext context,
  ProviderContainer container,
  String path,
  ProgramKind? program,
) async {
  final l = context.l10n;
  final app = container.read(openWardProvider);
  final key = container.read(termiusKeyProvider);
  final confirmed = program == ProgramKind.termius;
  Future<(ProgramRead, ProgramPreview?)> work() async {
    final read = await (key == null
        ? app.readProgram(path: path, termiusConfirmed: confirmed)
        : app.readProgramWithKey(
            path: path,
            termiusKey: key,
            termiusConfirmed: confirmed,
          ));
    final data = read.data;
    if (data == null) return (read, null);
    // Locked meanwhile, what it read waits for the vault to open.
    await vaultInView(container);
    try {
      return (read, await app.previewProgram(data: data));
    } catch (_) {
      data.dispose();
      rethrow;
    }
  }

  final (ProgramRead, ProgramPreview?) found;
  try {
    found = await withProgress(
      context,
      program == null ? l.readingFile : l.readingProgram(programName(program)),
      work(),
    );
  } catch (e) {
    // The vault locked while it read, say: told where it is seen.
    await vaultInView(container);
    showLateError(importErrorText(l, e), e);
    return null;
  }
  await vaultInView(container);
  return found;
}

/// Runs `future` behind a dialog that says what is going on.
Future<T> withProgress<T>(
  BuildContext context,
  String text,
  Future<T> future,
) async {
  final nav = Navigator.of(context, rootNavigator: true);
  final dialog = DialogRoute<void>(
    context: context,
    themes: InheritedTheme.capture(from: context, to: nav.context),
    barrierDismissible: false,
    builder: (context) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 16),
            Flexible(child: Text(text)),
          ],
        ),
      ),
    ),
  );
  // Open while the work runs; closed below, not awaited.
  unawaited(nav.push(dialog));
  try {
    return await future;
  } finally {
    // This one, wherever it is by now: another may be over it, or it may be
    // gone already.
    if (dialog.isCurrent) {
      nav.pop();
    } else if (dialog.isActive) {
      nav.removeRoute(dialog);
    }
  }
}

String readFailureText(AppLocalizations l, ReadFailure f) {
  final program = f.program == null ? '' : programName(f.program!);
  return switch (f.kind) {
    ReadFailureKind.notRecognized => l.readNotRecognized,
    // The core's words are in «Detalles».
    ReadFailureKind.unreadable => l.readUnreadable,
    ReadFailureKind.format => l.readFormat(program),
    ReadFailureKind.termiusNotFound => l.readTermiusNotFound,
    // The second is asked about instead of shown.
    ReadFailureKind.termiusKeychain ||
    ReadFailureKind.termiusUnconfirmed => switch (defaultTargetPlatform) {
      // Nothing to «Allow» there: it gave nothing, or on Linux is locked.
      TargetPlatform.windows => l.readTermiusKeychainWindows,
      TargetPlatform.linux => l.readTermiusKeychainOther,
      _ => l.readTermiusKeychain,
    },
    ReadFailureKind.termiusNoKey => l.readTermiusNoKey,
    ReadFailureKind.termiusWrongKey => l.readTermiusWrongKey,
    ReadFailureKind.termiusNoSecretTool => l.readTermiusNoSecretTool,
    ReadFailureKind.termiusTooBig => l.readTermiusTooBig,
  };
}

/// Those the core has something to add to.
const _withDetails = {
  ReadFailureKind.unreadable,
  ReadFailureKind.format,
  ReadFailureKind.termiusKeychain,
  ReadFailureKind.termiusTooBig,
};

Future<void> showReadFailure(BuildContext context, ReadFailure f) {
  final l = context.l10n;
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l.readFailedTitle),
      content: SizedBox(width: 460, child: Text(readFailureText(l, f))),
      actions: [
        if (_withDetails.contains(f.kind)) DetailsButton(f),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.ok),
        ),
      ],
    ),
  );
}

/// [ProgramItem.unsupported] of a host without an address, which is not
/// about its protocol (`NO_ADDRESS` in the core).
const noAddress = 'no-address';

/// What a host that cannot come uses, as people call it.
String protocolName(String p) => switch (p) {
  'telnet' => 'Telnet',
  'mosh' => 'Mosh',
  'serial' => 'Serial',
  'rdp' ||
  'vnc' ||
  'ftp' ||
  'sftp' ||
  'rsh' ||
  'xdmcp' ||
  'wsl' => p.toUpperCase(),
  'aws s3' => 'AWS S3',
  _ => p.isEmpty ? p : p[0].toUpperCase() + p.substring(1),
};

/// What did not come, in the user's language, by the kind the core
/// gives it.
String featureName(AppLocalizations l, ProgramWarning w) => switch (w.missing) {
  MissingKind.x11 => l.featureX11,
  MissingKind.socks4Proxy => l.featureSocks4,
  MissingKind.telnetProxy => l.featureTelnetProxy,
  MissingKind.proxy => l.featureProxy(w.detail),
  MissingKind.incompleteProxy => l.featureIncompleteProxy,
  MissingKind.hardwareKey => l.featureHardwareKey,
  MissingKind.tabbyVaultKey => l.featureTabbyVault,
  MissingKind.secureCrtGlobalKey => l.featureSecureCrtGlobalKey,
  MissingKind.mobaCredential => l.featureMobaCredential,
  MissingKind.jumpNotSsh => l.featureJumpNotSsh,
  MissingKind.jumpThrough => l.featureJumpThrough(w.detail),
  MissingKind.jumpItself => l.featureJumpItself,
  MissingKind.firewall => l.featureFirewall(w.detail),
  null => w.detail,
};

/// What a program's file calls a setting, in words; as it is, if it is one
/// that the importers do not name yet.
String valueName(AppLocalizations l, String field) => switch (field) {
  'port' || 'PortNumber' || '[SSH2] Port' => l.valuePort,
  'hostname' => l.valueAddress,
  'speed' => l.valueSpeed,
  'parity' || 'SerialParity' || '[Serial] Parity' => l.valueParity,
  'SerialDataBits' || '[Serial] Data Bits' => l.valueDataBits,
  'SerialStopHalfbits' || '[Serial] Stop Bits' => l.valueStopBits,
  'SerialFlowControl' => l.valueFlowControl,
  'PortForwardings' => l.valueForwarding,
  _ => field,
};

/// `detail` is `field=value`.
String _badValue(AppLocalizations l, String who, String detail) {
  final at = detail.indexOf('=');
  final field = at < 0 ? detail : detail.substring(0, at);
  final value = at < 0 ? '' : detail.substring(at + 1);
  return switch (field) {
    'folder' => l.warnFolderLeftOut(who.isEmpty ? value : who),
    // A row of a sheet without an address: nothing of it came.
    'hostname' when value.isEmpty => l.checkNoAddress(who),
    _ when value.isEmpty => l.warnFeature(who, valueName(l, field)),
    _ => l.warnValue(who, valueName(l, field), value),
  };
}

String warningText(AppLocalizations l, ProgramWarning w) {
  final who = w.subject ?? '';
  return switch (w.kind) {
    ProgramWarningKind.mosh => l.warnMosh(who),
    ProgramWarningKind.startupCommand => l.warnStartupCommand(who),
    ProgramWarningKind.proxyCommand => l.warnProxyCommand(who, w.detail),
    ProgramWarningKind.agentForward => l.warnAgentForward(who),
    ProgramWarningKind.openTunnel => l.warnOpenTunnel(who, w.detail),
    ProgramWarningKind.tunnelAutostart => l.warnTunnelAutostart(who),
    ProgramWarningKind.brokenTunnel => l.warnBrokenTunnel(who),
    ProgramWarningKind.unsupported =>
      who.isEmpty
          ? l.warnFeatureGeneral(featureName(l, w))
          : l.warnFeature(who, featureName(l, w)),
    ProgramWarningKind.badValue => _badValue(l, who, w.detail),
    ProgramWarningKind.shared => l.warnShared(int.tryParse(w.detail) ?? 0),
    ProgramWarningKind.hostChain => l.warnHostChain,
    ProgramWarningKind.incomplete => l.warnIncomplete(who),
    ProgramWarningKind.groupCycle => l.warnGroupCycle(who),
    ProgramWarningKind.unreadable => l.warnPartlyUnreadable(
      int.tryParse(w.detail) ?? 0,
    ),
  };
}
