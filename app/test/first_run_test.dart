// The guide of the first run.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/welcome/first_run.dart';

import 'lock_fakes.dart';
import 'phone.dart';

/// With no `~/.ssh/config` to bring.
class _Core extends LockCore {
  @override
  Future<List<ImportPreview>> previewSshConfig({String? file}) async =>
      const [];
}

void main() {
  setUpAll(initPhone);

  testWidgets('the number of the current step reads on its fill', (
    tester,
  ) async {
    // Here what goes on the main button does not read on the accent.
    final theme = OwThemes.papel;
    await startPhone(
      tester,
      phoneContainer(_Core()),
      home: const FirstRun(),
      theme: theme,
    );
    expect(
      tester.widget<Text>(find.text('1')).style!.color,
      theme.colors.onAccent,
    );
    expect(theme.colors.onAccent, isNot(theme.colors.onPrimary));
    await endPhone(tester);
  });
}
