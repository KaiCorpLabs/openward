import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'core/error_handlers.dart';
import 'core/fonts.dart';
import 'core/rust_init.dart';
import 'sftp/remote_edit.dart';
import 'src/rust/api/app.dart';
import 'startup.dart';
import 'ui/focus_ring.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  installErrorHandlers();
  KeyboardMode.watch();
  registerLicenses();
  runApp(const Startup(dataDir: _dataDir, open: _open));
}

/// OPENWARD_DATA: another data directory, to try things without touching
/// the real one.
Future<String> _dataDir() async =>
    Platform.environment['OPENWARD_DATA'] ??
    (await getApplicationSupportDirectory()).path;

Future<OpenWard> _open(String dir) async {
  await initRustLib();
  final app = await OpenWard.open(dataDir: dir);
  // The copies of remote files an earlier run left open.
  unawaited(cleanStaleOpenCopies());
  return app;
}
