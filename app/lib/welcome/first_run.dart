import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/library.dart';
import '../core/platform.dart';
import '../core/providers.dart';
import '../core/settings.dart';
import '../hosts/import_ssh_config.dart';
import '../import/import_dialog.dart';
import '../import/programs.dart';
import '../src/rust/api/programs.dart';
import '../l10n/l10n.dart';
import '../security/backups.dart';
import '../src/rust/api/vault.dart';
import '../ui/notices.dart';
import '../ui/page.dart';
import '../ui/themes.dart';
import '../ui/tokens.dart';
import '../ui/vaelik_mark.dart';
import '../ui/vaelik_signature.dart';
import '../ui/vigia.dart';
import '../ui/vigia_controls.dart';
import '../window/vigia_entry.dart';
import '../ui/widgets.dart';
import '../window/chrome.dart';
import '../window/shortcut_table.dart';
import 'whats_new.dart';

part 'vigia_guide.dart';

/// The guide on the first run, with nothing saved yet: bring the hosts of
/// `~/.ssh/config`, choose how the app looks, and the shortcuts to start.
/// Skipping it, or finishing, marks it done for good.
class FirstRun extends ConsumerStatefulWidget {
  const FirstRun({super.key, this.onQuick});
  final VoidCallback? onQuick;

  @override
  ConsumerState<FirstRun> createState() => _FirstRunState();
}

class _FirstRunState extends ConsumerState<FirstRun> {
  int _step = 0;
  List<ImportPreview>? _previews;
  List<String> _only = const [];
  bool _importing = false;

  /// Other programs on this computer: Termius, Tabby…
  List<FoundProgram> _found = const [];

  bool _scanned = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The desktop guide opens the standard import review on demand.
    if (_scanned || Vigia.of(context)) return;
    _scanned = true;
    unawaited(
      ref
          .read(vaelikProvider)
          .installedPrograms()
          .then((f) => mounted ? setState(() => _found = f) : null)
          .catchError((_) {}),
    );
    unawaited(
      ref
          .read(hostsRepositoryProvider)
          .previewSshConfig(ref.read(sshConfigFileProvider))
          .then((p) => mounted ? setState(() => _previews = p) : null)
          .catchError((_) => mounted ? setState(() => _previews = []) : null),
    );
  }

  void _guideStep(int step) => setState(() => _step = step);

  void _done() {
    ref
        .read(settingsProvider.notifier)
        .update((s) => s.copyWith(welcomed: true, seenNews: newsVersion));
  }

  Future<void> _import() async {
    setState(() => _importing = true);
    try {
      final file = ref.read(sshConfigFileProvider);
      final report = await ref
          .read(hostsRepositoryProvider)
          .importSshConfig(file, only: _only);
      if (mounted && reportNeedsLook(report)) {
        await showImportReport(context, report);
      }
    } catch (e) {
      if (mounted) {
        showErrorNotice(
          ScaffoldMessenger.of(context),
          context.l10n.importFailed(errorReason(context.l10n, e)),
          e,
        );
      }
    }
    if (!mounted) return;
    setState(() {
      _importing = false;
      _step = 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final theme = Theme.of(context);
    final steps = [l.stepImport, l.stepAppearance, l.stepReady];
    if (Vigia.of(context)) return _guide(context, theme);
    return Scaffold(
      backgroundColor: c.window,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: OwSize.control(topBarHeight),
            child: Row(
              children: [
                const Expanded(child: WindowDragArea()),
                Padding(
                  padding: const EdgeInsets.only(right: OwSpace.s6),
                  child: TextButton(
                    onPressed: _done,
                    style: TextButton.styleFrom(foregroundColor: c.textMuted),
                    child: Text(l.skipGuide),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  OwSpace.s12,
                  OwSpace.s4,
                  OwSpace.s12,
                  OwSpace.s24,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Stepper(steps: steps, current: _step),
                      const SizedBox(height: 20),
                      ...switch (_step) {
                        0 => _importStep(context, theme),
                        1 => _appearanceStep(context, theme),
                        _ => _readyStep(context, theme),
                      },
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _importStep(BuildContext context, ThemeData theme) {
    final l = context.l10n;
    final c = context.ow.colors;
    final previews = _previews;
    final found = previews != null && previews.isNotEmpty;
    return [
      const Align(
        alignment: AlignmentDirectional.centerStart,
        child: VaelikMark(size: 56),
      ),
      const SizedBox(height: 14),
      Semantics(
        header: true,
        child: Text(l.welcomeTitle, style: theme.textTheme.headlineSmall),
      ),
      const SizedBox(height: 8),
      if (previews == null)
        const LinearProgressIndicator()
      else
        Text(
          found
              ? '${l.importFound(previews.length)} ${l.importKeepsFile}'
              : Device.mobile
              ? l.welcomeNoConfigMobile
              : l.welcomeNoConfig,
          style: TextStyle(color: c.textMuted, height: 1.5),
        ),
      if (found) ...[
        const SizedBox(height: 18),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 380),
          child: ImportPicker(
            previews: previews,
            onChanged: (only) => setState(() => _only = only),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          l.importIntoGroup,
          style: TextStyle(fontSize: OwText.small, color: c.textSubtle),
        ),
      ],
      const SizedBox(height: 18),
      _otherPrograms(context),
      const SizedBox(height: 20),
      Row(
        children: [
          Expanded(
            child: Text(
              found ? l.importLater : '',
              style: TextStyle(fontSize: OwText.small, color: c.textSubtle),
            ),
          ),
          if (found) ...[
            OutlinedButton(
              onPressed: () => setState(() => _step = 1),
              child: Text(l.notNow),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: _only.isEmpty || _importing ? null : _import,
              child: Text(l.importN(_only.length)),
            ),
          ] else
            FilledButton(
              onPressed: previews == null
                  ? null
                  : () => setState(() => _step = 1),
              child: Text(l.next),
            ),
        ],
      ),
    ];
  }

  /// Termius, Tabby… found here, and a way to a file another program
  /// exported.
  Widget _otherPrograms(BuildContext context) {
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    return Container(
      padding: const EdgeInsets.fromLTRB(
        OwSpace.s7,
        OwSpace.s5,
        OwSpace.s7,
        OwSpace.s3,
      ),
      decoration: BoxDecoration(
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_found.isNotEmpty) ...[
            SectionLabel(l.alsoOnThisComputer),
            for (final f in _found)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: OwSpace.s4),
                child: Row(
                  children: [
                    ProgramTile(programInitial(f.program)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            programName(f.program),
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            foundText(l, f),
                            style: TextStyle(
                              fontSize: OwText.small,
                              color: c.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    OutlinedButton(
                      onPressed: () => runImport(
                        context,
                        ref,
                        ProgramSource(f.path, f.program),
                      ),
                      child: Text(
                        f.program == ProgramKind.termius
                            ? l.readTermius
                            : l.review,
                      ),
                    ),
                  ],
                ),
              ),
            Divider(height: 1, color: c.border),
          ],
          Padding(
            padding: const EdgeInsets.symmetric(vertical: OwSpace.s2),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  l.comingFromOther,
                  style: TextStyle(fontSize: OwText.small, color: c.textMuted),
                ),
                TextButton(
                  onPressed: () => showImport(context, ref, sshConfig: false),
                  child: Text(l.chooseExportedFile),
                ),
                TextButton(
                  key: const ValueKey('firstRun.restore'),
                  onPressed: () => restoreCopy(context, ref),
                  child: Text(l.restoreCopy),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _appearanceStep(BuildContext context, ThemeData theme) {
    final l = context.l10n;
    final c = context.ow.colors;
    final choice = ref.watch(settingsProvider.select((s) => s.theme));
    void choose(ThemeChoice t) =>
        ref.read(settingsProvider.notifier).update((s) => s.copyWith(theme: t));
    return [
      if (Vigia.of(context))
        VigiaHeading(l.vigiaGuideTheme)
      else
        Semantics(
          header: true,
          child: Text(
            l.appearanceStepTitle,
            style: theme.textTheme.headlineSmall,
          ),
        ),
      const SizedBox(height: 8),
      Text(l.appearanceStepBody, style: TextStyle(color: c.textMuted)),
      const SizedBox(height: 18),
      Row(
        children: [
          for (final (t, name, themes) in [
            (
              ThemeChoice.system,
              l.themeSystem,
              [OwThemes.papel, OwThemes.grafito],
            ),
            (ThemeChoice.light, l.themeLight, [OwThemes.papel]),
            (ThemeChoice.dark, l.themeDark, [OwThemes.grafito]),
          ]) ...[
            if (t != ThemeChoice.system) const SizedBox(width: 12),
            Expanded(
              child: _ThemeCard(
                name: name,
                themes: themes,
                selected: choice == t,
                onTap: () => choose(t),
              ),
            ),
          ],
        ],
      ),
      const SizedBox(height: 24),
      if (!Vigia.of(context))
        Row(
          children: [
            const Spacer(),
            OutlinedButton(
              onPressed: () => setState(() => _step = 0),
              child: Text(l.back),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: () => setState(() => _step = 2),
              child: Text(l.next),
            ),
          ],
        ),
    ];
  }

  List<Widget> _readyStep(BuildContext context, ThemeData theme) {
    final l = context.l10n;
    final c = context.ow.colors;
    Widget shortcut(String keys, String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: OwSpace.s3),
      child: Row(
        children: [
          SizedBox(
            width: heightForText(context, 92),
            child: Align(alignment: Alignment.centerLeft, child: KeyCap(keys)),
          ),
          Expanded(child: Text(text)),
        ],
      ),
    );
    return [
      if (Vigia.of(context))
        VigiaHeading(l.vigiaGuideShortcuts)
      else
        Semantics(
          header: true,
          child: Text(l.readyTitle, style: theme.textTheme.headlineSmall),
        ),
      const SizedBox(height: 8),
      Text(l.readyBody, style: TextStyle(color: c.textMuted)),
      const SizedBox(height: 16),
      shortcut(AppShortcut.openLocal.label(l), l.shortcutLocal),
      shortcut(AppShortcut.palette.label(l), l.shortcutSearch),
      shortcut(AppShortcut.newHost.label(l), l.shortcutNewHost),
      shortcut(AppShortcut.settings.label(l), l.shortcutSettings),
      const SizedBox(height: 24),
      if (!Vigia.of(context))
        Row(
          children: [
            const Spacer(),
            OutlinedButton(
              onPressed: () => setState(() => _step = 1),
              child: Text(l.back),
            ),
            const SizedBox(width: 8),
            FilledButton(onPressed: _done, child: Text(l.start)),
          ],
        ),
    ];
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.steps, required this.current});

  final List<String> steps;
  final int current;

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    return Wrap(
      spacing: 8,
      children: [
        for (var i = 0; i < steps.length; i++)
          Semantics(
            selected: i == current,
            child: Container(
              height: heightForText(context, 26),
              padding: const EdgeInsets.only(
                left: OwSpace.s2,
                right: OwSpace.s5,
              ),
              decoration: BoxDecoration(
                color: i == current ? c.accentSoft : Colors.transparent,
                borderRadius: BorderRadius.circular(context.ow.shape.round),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: heightForText(context, 18),
                    height: heightForText(context, 18),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i == current ? c.accent : null,
                      border: i == current
                          ? null
                          : Border.all(color: c.control),
                    ),
                    child: i < current
                        ? Icon(Icons.check, size: 12, color: c.accent)
                        : Text(
                            '${i + 1}',
                            style: TextStyle(
                              fontSize: OwText.small,
                              color: i == current ? c.onAccent : c.textMuted,
                            ),
                          ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    steps[i],
                    style: TextStyle(
                      fontSize: OwText.small,
                      color: i == current ? c.accentText : c.textMuted,
                      fontWeight: i == current
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// A choice of look, with a small picture of the window in it.
class _ThemeCard extends StatelessWidget {
  const _ThemeCard({
    required this.name,
    required this.themes,
    required this.selected,
    required this.onTap,
  });

  final String name;
  final List<OwTheme> themes;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    return Semantics(
      button: true,
      selected: selected,
      label: name,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
        child: Container(
          padding: const EdgeInsets.all(OwSpace.s4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
            border: Border.all(
              color: selected ? c.accent : c.control,
              width: 2,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 72,
                child: OwCardPicture(
                  selected: selected,
                  child: Row(
                    children: [
                      for (final t in themes)
                        Expanded(
                          child: _MiniWindow(
                            theme: Vigia.of(context)
                                ? vigiaTheme(t, const Settings())
                                : t,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              ExcludeSemantics(
                child: Text(
                  name,
                  style: const TextStyle(fontWeight: OwWeight.strong),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniWindow extends StatelessWidget {
  const _MiniWindow({required this.theme});

  final OwTheme theme;

  @override
  Widget build(BuildContext context) {
    final c = theme.colors;
    final t = theme.terminal;
    Widget line(Color color, double width) => FractionallySizedBox(
      widthFactor: width,
      child: Container(height: 3, color: color),
    );
    return ExcludeSemantics(
      child: Container(
        decoration: BoxDecoration(
          color: c.window,
          border: Border.all(color: c.border),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(width: 22),
            Expanded(
              child: Container(
                margin: theme.shape.insetTerminal
                    ? const EdgeInsets.all(OwSpace.s2)
                    : EdgeInsets.zero,
                padding: const EdgeInsets.all(OwSpace.s3),
                decoration: BoxDecoration(
                  color: t.background,
                  borderRadius: BorderRadius.circular(
                    theme.shape.insetTerminal ? 4 : 0,
                  ),
                  border: theme.shape.insetTerminal
                      ? Border.all(color: c.border)
                      : null,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    line(c.accent, 0.6),
                    const SizedBox(height: 4),
                    line(t.foreground, 0.85),
                    const SizedBox(height: 4),
                    line(c.info, 0.45),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
