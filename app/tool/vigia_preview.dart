// Local design review only. Packaged by preview-vigia-macos.sh.
// This file is not imported by the distributed app.
import 'package:vaelik/l10n/l10n.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:vaelik/ui/error_handlers.dart';
import 'package:vaelik/core/fonts.dart';
import 'package:vaelik/core/rust_init.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/src/rust/api/app.dart';
import 'package:vaelik/startup.dart';
import 'package:vaelik/ui/focus_ring.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/tokens.dart';
import 'package:vaelik/ui/vigia.dart';
import 'package:vaelik/ui/vigia_art.dart';
import 'package:vaelik/ui/vigia_controls.dart';
import 'package:vaelik/welcome/whats_new.dart';
import 'package:vaelik/window/chrome.dart';

import 'vigia_account_preview.dart';
import 'vigia_examples.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  installErrorHandlers();
  KeyboardMode.watch();
  registerLicenses();
  runApp(const Vigia(accountPreview: accountPreview, child: _Review()));
}

const _settings = Settings(
  language: Language.es,
  theme: ThemeChoice.dark,
  seenNews: newsVersion,
);

class _Review extends StatefulWidget {
  const _Review();
  @override
  State<_Review> createState() => _ReviewState();
}

class _ReviewState extends State<_Review> {
  bool? _sample;
  VigiaLab? _lab;

  @override
  void dispose() {
    unawaited(_lab?.stop());
    super.dispose();
  }

  // Fail closed when launched as the raw build or from the normal bundle.
  // Each run starts with an empty data dir. Never use VAELIK_DATA, the
  // application support folder, the user's SSH directory or shared temp.
  Future<String> _freshProfile() async {
    final env = Platform.environment;
    final root = env['VAELIK_REVIEW_ROOT'];
    if (root == null ||
        !RegExp(r'/Vaelik-Vigia-[0-9A-F-]{36}$').hasMatch(root) ||
        env['HOME'] != '$root/home' ||
        env['ZDOTDIR'] != '$root/home' ||
        env['SSH_AUTH_SOCK'] != '$root/no-agent' ||
        env['TMPDIR'] != '$root/tmp/' ||
        !Directory('$root/home').existsSync()) {
      throw StateError(
        'Usa la copia de revisión preparada por preview-vigia-macos.sh.',
      );
    }
    Directory.current = '$root/home';
    final dir = await Directory('$root/tmp').createTemp('profile-');
    final settings = _settings.copyWith(welcomed: _sample!);
    await File('${dir.path}/settings.json')
        .writeAsString(jsonEncode(settings.toJson()));
    return dir.path;
  }

  Future<Vaelik> _open(String path) async {
    await initRustLib();
    final app = await Vaelik.open(dataDir: path);
    if (_sample!) {
      try {
        await _lab?.stop();
        _lab = null;
        await app.continueWithoutEncryption();
        _lab = await VigiaLab.start(
          app,
          root: Platform.environment['VAELIK_REVIEW_ROOT']!,
          executable:
              '${File(Platform.resolvedExecutable).parent.path}/vigia-review',
        );
      } catch (_) {
        app.dispose();
        rethrow;
      }
    }
    return app;
  }

  @override
  Widget build(BuildContext context) {
    if (_sample != null) return Startup(dataDir: _freshProfile, open: _open);
    return MaterialApp(
      title: 'Vaelik · Vigía',
      debugShowCheckedModeBanner: false,
      theme: materialTheme(vigiaTheme(OwThemes.grafito, _settings)),
      home: Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            const VigiaPanorama(portrait: false, shadeTo: .30),
            const Align(
              alignment: Alignment.topCenter,
              child: SizedBox(height: topBarHeight, child: WindowDragArea()),
            ),
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(OwSpace.s24),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: VigiaArt.night.withValues(alpha: .94),
                    borderRadius: BorderRadius.circular(OwSpace.s12),
                    border: Border.all(
                      color: VigiaArt.cloud.withValues(alpha: .24),
                    ),
                  ),
                  child: SizedBox(
                    width: 492,
                    child: Padding(
                      padding: const EdgeInsets.all(OwSpace.s16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const VigiaPortrait(height: 86, compass: true),
                          const Text(
                            'Vaelik · Vigía',
                            style: TextStyle(
                              fontSize: OwText.wordmark,
                              fontWeight: OwWeight.strong,
                            ),
                          ),
                          const SizedBox(height: OwSpace.s5),
                          const Text(
                            'Usa solo datos de prueba. El perfil temporal se renueva al abrir la app. El terminal local y las conexiones que añadas son reales.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: OwText.lead,
                              color: VigiaArt.cloud,
                              height: 1.5,
                            ),
                          ),
                          const SizedBox(height: OwSpace.s12),
                          VigiaButton(
                            'Explorar con ejemplos locales',
                            after: Glyph.arrowRight,
                            tone: VigiaTone.primary,
                            onPressed: () => setState(() => _sample = true),
                          ),
                          const SizedBox(height: OwSpace.s4),
                          const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: OwSpace.s8,
                            ),
                            child: Text(
                              'Activa un servidor SSH solo en este Mac hasta cerrar la app. Cinco hosts simulados, SFTP de solo lectura y perfil sin cifrar.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: OwText.small,
                                color: VigiaArt.cloud,
                                height: 1.5,
                              ),
                            ),
                          ),
                          const SizedBox(height: OwSpace.s8),
                          VigiaButton(
                            'Probar el primer inicio',
                            icon: Glyph.keyRound,
                            tone: VigiaTone.link,
                            onPressed: () => setState(() => _sample = false),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
