import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/providers.dart';
import 'core/settings.dart';
import 'src/rust/api/app.dart';
import 'startup_error.dart';
import 'ui/notices.dart' show tellSettingsNotSaved;
import 'ui/themes.dart';
import 'ui/tokens.dart';

/// The window from the first moment: the theme's background while the core
/// opens the data, then the app, or what went wrong (UI-133).
class Startup extends StatefulWidget {
  const Startup({super.key, required this.dataDir, required this.open});

  /// Finds the data folder.
  final Future<String> Function() dataDir;

  /// Opens the core on it.
  final Future<Vaelik> Function(String dir) open;

  @override
  State<Startup> createState() => _StartupState();
}

class _StartupState extends State<Startup> {
  /// Made once: building this again does not build the app again.
  Widget _shown = const SizedBox.shrink();

  /// The first frame waits for the settings, that say its color.
  bool _held = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.deferFirstFrame();
    unawaited(_start());
  }

  @override
  void dispose() {
    _letDraw();
    super.dispose();
  }

  void _letDraw() {
    if (!_held) return;
    _held = false;
    WidgetsBinding.instance.allowFirstFrame();
  }

  void _show(Widget what) {
    if (!mounted) return;
    setState(() => _shown = what);
    _letDraw();
    // A hidden window gets no frames until it is shown, and what the app does
    // by itself (tunnels, the lock) does not wait for that: one of its own,
    // as runApp has.
    final binding = WidgetsBinding.instance;
    if (!binding.framesEnabled) binding.scheduleWarmUpFrame();
  }

  Future<void> _start() async {
    String? dir;
    try {
      dir = await widget.dataDir();
      final settings = File('$dir/settings.json');
      _show(_Opening(settings: readSettings(settings)));
      // Loading the core's library holds this thread: the background first,
      // if there is anyone to see it.
      if (WidgetsBinding.instance.framesEnabled) {
        await WidgetsBinding.instance.endOfFrame;
      }
      final core = await widget.open(dir);
      _show(
        ProviderScope(
          overrides: [
            vaelikProvider.overrideWithValue(core),
            settingsFileProvider.overrideWithValue(settings),
            tellNotSavedProvider.overrideWithValue(tellSettingsNotSaved),
          ],
          child: const VaelikApp(),
        ),
      );
    } catch (e) {
      // Rather than an empty window: what happened, and where the data is.
      _show(StartupErrorApp(error: e, dataDir: dir));
    }
  }

  @override
  Widget build(BuildContext context) => _shown;
}

/// While the core opens: the background the app will have and, only if it
/// takes a while, its name and a line that moves.
class _Opening extends StatefulWidget {
  const _Opening({required this.settings});

  final Settings settings;

  @override
  State<_Opening> createState() => _OpeningState();
}

class _OpeningState extends State<_Opening> {
  bool _slow = false;
  late final Timer _wait;

  @override
  void initState() {
    super.initState();
    _wait = Timer(
      const Duration(milliseconds: 300),
      () => setState(() => _slow = true),
    );
  }

  @override
  void dispose() {
    _wait.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    final contrast =
        settings.systemContrast && MediaQuery.highContrastOf(context);
    final ow = (contrast ? contrastTheme : resolveTheme)(
      settings,
      switch (settings.theme) {
        ThemeChoice.system => MediaQuery.platformBrightnessOf(context),
        ThemeChoice.dark => Brightness.dark,
        ThemeChoice.light => Brightness.light,
      },
    );
    return ColoredBox(
      color: ow.colors.surface,
      child: !_slow
          ? const SizedBox.expand()
          : Theme(
              data: materialTheme(ow),
              child: _Name(
                still: switch (settings.motion) {
                  MotionChoice.system => MediaQuery.disableAnimationsOf(
                    context,
                  ),
                  MotionChoice.reduce => true,
                  MotionChoice.full => false,
                },
              ),
            ),
    );
  }
}

class _Name extends StatelessWidget {
  const _Name({required this.still});

  /// Motion is reduced: the line does not move.
  final bool still;

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Vaelik', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: OwSpace.s8),
            ExcludeSemantics(
              child: SizedBox(
                width: 120,
                child: LinearProgressIndicator(
                  minHeight: 2,
                  value: still ? 1 : null,
                  color: c.accent,
                  backgroundColor: c.accentSoft,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
