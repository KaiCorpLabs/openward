import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'core/fonts.dart';
import 'core/rust_init.dart';
import 'sftp/remote_edit.dart';
import 'src/rust/api/app.dart';
import 'startup.dart';
import 'ui/error_handlers.dart';
import 'ui/focus_ring.dart';
import 'ui/vigia.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  installErrorHandlers();
  KeyboardMode.watch();
  registerLicenses();
  runApp(
    const Vigia(
      enabled: bool.fromEnvironment('VAELIK_VIGIA', defaultValue: true),
      child: Startup(dataDir: _dataDir, open: _open),
    ),
  );
}

/// VAELIK_DATA: another data directory, to try things without touching
/// the real one.
Future<String> _dataDir() async =>
    Platform.environment['VAELIK_DATA'] ??
    (await getApplicationSupportDirectory()).path;

Future<Vaelik> _open(String dir) async {
  await initRustLib();
  final app = await Vaelik.open(dataDir: dir);
  // The copies of remote files an earlier run left open.
  unawaited(cleanStaleOpenCopies());
  return app;
}
